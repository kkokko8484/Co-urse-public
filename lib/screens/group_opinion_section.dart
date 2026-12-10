import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/group.dart';
import '../models/group_opinion.dart';
import '../models/models.dart';
import '../models/transport.dart';
import '../services/group_consensus.dart';
import '../services/group_course_reasons.dart';
import '../services/group_kept_line.dart';
import '../services/group_recommend_service.dart';
import '../services/group_request_pick.dart';
import '../services/group_service.dart';
import '../services/ride_leg_service.dart';
import '../widgets/course_reasons.dart';
import '../widgets/course_timeline.dart';
import '../widgets/primary_button.dart';
import 'group_candidate_detail_screen.dart' show MyTasteLine, courseStopOf;
import 'place_detail_screen.dart';
import '../widgets/host_finish_button.dart';

/// 대기실 의견 받기 영역: '우리 코스' (2026-12-03 최종 방식 → 2026-12-07 'AI에게 수정 요청하기 → 마감에 한 번에 합치기').
/// - 모두의 취향을 섞어 짠 코스 1개를 앱 코스 카드로 보여 준다. 내 설문 답과 맞는 곳에만 '내 취향 반영 · 일식' (내 것만).
/// - 코스 아래 버튼 하나 [AI에게 수정 요청하기]: 칩으로 고르거나 말로 요청한다 (한 사람 최대 3개, 한 칸에 하나, 2026-12-08 B안).
///   장소는 보여 주지 않고 요청만 기억한다 (코드가 그 칸 자리에서 고른 종류에 맞는 후보를 미리 찾아 둔다, [GroupRecommendService.takePick]).
///   괜찮으면 [이대로 좋아요]. 요청을 내면 좋아요가 풀리고, 좋아요를 누르면 요청이 지워진다. 안 눌러도 마감에 확정된다.
/// - 모두 [이대로 좋아요]면 바로, 아니면 방장이 정한 마감에 모두의 요청을 한 번에 합쳐 확정한다 (GroupService._finishOpinions).
/// - 다른 사람이 무엇을 냈는지는 보이지 않는다 (응답한 사람 수와, 요청이 있으면 마감에 합친다는 말만).
/// - 2026-12-08 가독성 C안: 마감 상자는 한 줄(남은 시간 · 확정 시각 | 응답 수), 그 아래 'AI가 이렇게 짠 이유' 띠 하나.
///   코스 위아래에 흩어져 있던 안내(모두의 취향·모두에게 지킨 것[GroupKeptLine]·구성 바꿈·날씨·대신 넣은 곳·주의)는
///   띠를 누르면 나오는 창에 모으고, 장소 카드엔 작은 배지(알레르기 확인·대신 넣은 곳)만 ([GroupCourseReasons]).
///   내 요청은 테두리 상자 안에, 요청을 보냈다는 상자와 고정 안내 줄은 뺐다 (마감 시각과 겹쳐서).
class GroupOpinionSection extends StatefulWidget {
  final GroupSession session;
  final List<GroupMember> members;
  final String? myUserId;

  /// 의견 받기 계산 재료 읽기 (테스트에서 바꿔 끼운다). 없으면 Firestore에서 읽는다 ([GroupService.loadConsensus])
  final Future<GroupConsensusState?> Function(String sessionId)? loadConsensus;

  /// 칩으로 고른 요청 하나 받기 (테스트에서 바꿔 끼운다). 없으면 [GroupRecommendService.takePick]
  final GroupRequestTake? takePick;

  /// 말 → 칩 값 (테스트에서 바꿔 끼운다). 없으면 [GroupRecommendService.understandRequest]
  final GroupRequestUnderstand? understandRequest;

  const GroupOpinionSection({
    super.key,
    required this.session,
    required this.members,
    required this.myUserId,
    this.loadConsensus,
    this.takePick,
    this.understandRequest,
  });

  @override
  State<GroupOpinionSection> createState() => _GroupOpinionSectionState();
}

/// 칩으로 고른 요청 하나 받기: (계산 재료, 고른 것, 이미 낸 내 요청, 말로 했으면 그 말) → 받은 결과
typedef GroupRequestTake = Future<RequestTaken> Function(
  GroupConsensusState state,
  RequestPick pick,
  List<GroupRequest> existing,
  String text,
);

/// 말 → 칩 값: (계산 재료, 한 말) → 알아들은 것
typedef GroupRequestUnderstand = Future<RequestUnderstanding> Function(GroupConsensusState state, String text);

class _GroupOpinionSectionState extends State<GroupOpinionSection> {
  // 처음 쓸 때 만든다. 화면을 열면 '모두에게 지킨 것' 재료를 읽느라 바로 쓴다 (테스트는 [GroupOpinionSection.loadConsensus]로
  // 바꿔 끼운다. Firebase가 없어 만들지 못해도 [_consensus]가 받아 그 줄만 걷는 시간으로 그린다)
  late final GroupService _service = GroupService();
  Future<GroupConsensusState?>? _state;
  int _stateRound = -1;
  bool _busy = false;

  GroupSession get _session => widget.session;

  /// 열려 있는 'AI에게 수정 요청하기' 창 (의견 받기가 끝나면 닫는다)
  BuildContext? _sheetContext;

  /// 2026-12-10 에뮬레이터·웹 시험: 친구가 요청 창을 열어 둔 채 방장이 마치면 창이 그대로 남아,
  /// 확정된 뒤에도 AI를 부르고 '요청을 받지 못했어요. 잠시 뒤 다시 해 주세요'를 봤다. 합치기가 시작되면 창을 닫는다.
  void _closeSheet() {
    final sheet = _sheetContext;
    _sheetContext = null;
    if (sheet == null || !sheet.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(sheet);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (sheet.mounted) Navigator.of(sheet).pop();
      messenger?.showSnackBar(const SnackBar(content: Text('의견 받기가 끝나서 요청 창을 닫았어요')));
    });
  }

  @override
  void didUpdateWidget(covariant GroupOpinionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.session.collectingOpinions) _closeSheet();
  }

  @override
  void dispose() {
    // 합치는 동안은 대기실 대신 합치기 화면이 떠서 이 부분이 사라진다
    _closeSheet();
    super.dispose();
  }

  /// 이번 코스의 계산 재료 (코스가 바뀌면 다시 읽는다. 못 읽었으면 다음에 다시).
  Future<GroupConsensusState?> _consensus() {
    if (_state == null || _stateRound != _session.round) {
      _stateRound = _session.round;
      _state = Future<GroupConsensusState?>.sync(() => (widget.loadConsensus ?? _service.loadConsensus)(_session.id))
          .then<GroupConsensusState?>((s) => s, onError: (Object e) {
        debugPrint('의견 받기 재료 읽기 실패: $e');
        return null;
      });
    }
    return _state!;
  }

  GroupMember? get _me => widget.members.where((m) => m.userId == widget.myUserId).firstOrNull;

  List<GroupRequest> get _myRequests => _me?.requestsIn(_session.round) ?? const [];

  bool get _liked => _me?.likedIn(_session.round) ?? false;

  Future<bool> _run(Future<void> Function() action, String failText) async {
    setState(() => _busy = true);
    try {
      await action();
      return true;
    } catch (e) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$failText\n${groupErrorMessage(e)}')),
      );
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _like() async {
    await _run(
      () => _service.submitOpinion(
        sessionId: _session.id,
        opinion: GroupOpinion(
          userId: widget.myUserId ?? '',
          kind: GroupOpinion.like,
          at: DateTime.now(),
          round: _session.round,
        ),
      ),
      '의견을 보내지 못했어요.',
    );
  }

  Future<void> _withdrawLike() async {
    await _run(
      () => _service.withdrawOpinion(sessionId: _session.id, round: _session.round),
      '의견을 거두지 못했어요.',
    );
  }

  Future<bool> _saveRequests(List<GroupRequest> requests) => _run(
        () => _service.saveRequests(sessionId: _session.id, round: _session.round, requests: requests),
        '요청을 저장하지 못했어요.',
      );

  /// 내 요청 하나 지우기
  Future<void> _deleteRequest(GroupRequest request) =>
      _saveRequests([for (final r in _myRequests) if (r.id != request.id) r]);

  /// 내 요청 순서 올리기 (먼저 적은 것이 1순위)
  Future<void> _raiseRequest(GroupRequest request) {
    final list = [..._myRequests];
    final i = list.indexWhere((r) => r.id == request.id);
    if (i <= 0) return Future.value();
    list
      ..removeAt(i)
      ..insert(i - 1, request);
    return _saveRequests([for (var k = 0; k < list.length; k++) list[k].withPriority(k + 1)]);
  }

  /// [AI에게 수정 요청하기]: 채팅 창을 연다
  Future<void> _openChat() async {
    setState(() => _busy = true);
    final state = await _consensus();
    if (!mounted) return;
    setState(() => _busy = false);
    if (state == null || state.round != _session.round) {
      _state = null;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('코스 정보를 불러오지 못했어요. 잠시 뒤 다시 해 주세요.')),
      );
      return;
    }
    final service = GroupRecommendService();
    // 활동 칩을 그 칸 시각에 맞춰 흐리게 할 때 쓴다 (못 구하면 흐리게 하지 않고 연다)
    var times = const <String, ({String range, DateTime at, int minutes})>{};
    try {
      times = service.slotTimes(_session, state);
    } catch (e) {
      debugPrint('요청 창 칸 시간 계산 실패: $e');
    }
    final take = widget.takePick ??
        (GroupConsensusState state, RequestPick pick, List<GroupRequest> existing, String text) => service.takePick(
              session: _session,
              state: state,
              userId: widget.myUserId ?? '',
              pick: pick,
              text: text,
              existing: existing,
            );
    final understand = widget.understandRequest ??
        (GroupConsensusState state, String text) =>
            service.understandRequest(session: _session, state: state, text: text);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        _sheetContext = sheetContext;
        return GroupRequestChatSheet(
          // '이 장소로 코스 짜기'로 고른 1번 가게는 바꾸기 요청을 받지 않는다 (2026-12-10 점검)
          slots: [
            for (final (i, p) in state.draft.indexed)
              if (!(i == 0 && _session.startPlace != null)) p.slot,
          ],
          times: times,
          current: () => _myRequests,
          take: (pick, existing, text) => take(state, pick, existing, text),
          understand: (text) => understand(state, text),
          save: _saveRequests,
        );
      },
    );
    _sheetContext = null;
  }

  /// 방장: 마감을 기다리지 않고 지금까지 낸 요청으로 정한다
  Future<void> _finishNow() async {
    // 마치기로 한 방장 자신은 기다리는 사람으로 세지 않는다 (2026-12-10 에뮬레이터: 방장에게 '아직 민소정님이…'로 보였다)
    final waiting = [
      for (final m in _session.opinionVotersAmong(widget.members))
        if (!m.respondedIn(_session.round) && m.userId != widget.myUserId) m.nickname,
    ];
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('의견 받기를 지금 마칠까요?'),
        content: Text(
          '${waiting.isEmpty ? '' : '아직 ${waiting.join(', ')}님이 응답하지 않았어요. '}'
          '지금까지 낸 요청을 한 번에 합쳐서 바로 정해요. 아무도 손해 보지 않는 요청만 반영해요.',
          style: AppText.body,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('취소')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('지금 마치기')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() => _service.finishOpinionsNow(_session.id), '의견 받기를 마치지 못했어요.');
  }

  /// 장소 카드를 누르면 장소 정보 (사진·후기·영업시간). 맞춤 후기 요약은 모임 모두의 설문 답을 합쳐서 쓴다.
  void _openPlace(List<CourseStop> stops, int i) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlaceDetailScreen(
          stop: stops[i],
          index: i,
          reviewContext: ReviewContext(situation: _session.situation, groupSessionId: _session.id),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final candidate = _session.candidates.firstOrNull;
    if (candidate == null) return const SizedBox.shrink();
    final stops = [for (final s in candidate.stops) courseStopOf(s)];
    // 대기실을 열 때마다 길 찾기 API를 부르지 않게 직선거리 어림으로 (장소 정보·일정에서는 실제 길로)
    final walks = WalkInfo.estimateAll(stops);
    // 탈것 구간 (2026-12-05 이동 수단): 여기서도 어림값만 보여 준다
    final rides = RideLegService.ridesOf(stops, _session.transportMode, _session.walkLimit);
    final car = _session.transportMode == TransportMode.car;
    final merging = _session.mergingAt != null;
    final voters = _session.opinionVotersAmong(widget.members);
    final responded = voters.where((m) => m.respondedIn(_session.round)).length;
    final requestCount = voters.fold<int>(0, (t, m) => t + m.requestsIn(_session.round).length);
    // 번개 모임은 마감 없이 모두 좋아요를 누르거나 방장이 마친다 (null, 2026-12-09)
    final DateTime? deadline = _session.isFlash ? null : GroupService.voteForcedEnd(_session);
    final myId = widget.myUserId;
    final isMember = _me != null;
    final canAct = isMember && !merging;
    final mine = _myRequests;
    // 가기 전에 확인할 것과 대신 넣은 곳은 장소 카드에 작은 배지로도 (자세한 말은 창에)
    final cautions = GroupCourseReasons.cautionsOf(candidate);
    final badges = GroupCourseReasons.badgesFor(
      candidate.stops,
      GroupCourseReasons.reasonsOf(candidate, myUserId: myId),
      cautions,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('우리 코스', style: AppText.title2),
        const SizedBox(height: 12),
        _StatusBar(deadline: deadline, responded: responded, total: voters.length),
        const SizedBox(height: 10),
        // 이 코스를 이렇게 짠 이유: 띠 하나로 모으고 누르면 창 (2026-12-08).
        // 모두에게 지킨 것(예산·못 먹는 음식·걷는 시간 중 실제로 지킨 것만, 2026-12-07)은 계산 재료를 읽은 뒤에 더한다.
        FutureBuilder<GroupConsensusState?>(
          future: _consensus(),
          builder: (context, snapshot) {
            final kept = snapshot.connectionState != ConnectionState.done
                ? const <String>[]
                : GroupKeptLine.items(
                    state: snapshot.data,
                    round: _session.round,
                    stops: candidate.stops,
                    walkMinutes: [for (final w in walks) w?.minutes],
                    rides: rides,
                    walkLimit: _session.walkLimit,
                  );
            final reasons = GroupCourseReasons.reasonsOf(candidate, kept: kept, myUserId: myId);
            return CourseReasonBanner(
              preview: GroupCourseReasons.preview(reasons),
              onTap: () => showCourseReasonsSheet(
                context,
                summary: candidate.summary,
                reasons: reasons,
                cautions: cautions,
              ),
            );
          },
        ),
        const SizedBox(height: 16),
        for (var i = 0; i < stops.length; i++) ...[
          CourseStopTile(
            index: i,
            stop: stops[i],
            isLast: i == stops.length - 1,
            cardFooter: MyTasteLine.at(candidate.stops, i, myId),
            badges: i < badges.length ? badges[i] : const [],
            onTap: () => _openPlace(stops, i),
          ),
          if (i < stops.length - 1)
            if (rides[i])
              RideRow(
                mode: _session.transportMode,
                from: stops[i],
                to: stops[i + 1],
                toNumber: i + 2,
                departAt: RideLegService.departAt(_session.date, stops[i].timeRange),
                measure: false,
              )
            else
              WalkRow(
                walk: walks[i],
                limit: _session.walkLimit,
                note: car && i == rides.indexOf(false) && rides.contains(true) ? '차는 주차장에 두고 걸어요' : '',
              ),
        ],
        const SizedBox(height: 24),
        if (merging)
          const _Box(
            child: Row(
              children: [
                SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 10),
                Expanded(child: Text('모두의 요청을 모아 코스를 정하고 있어요...', style: AppText.body)),
              ],
            ),
          )
        else if (isMember) ...[
          _RequestPanel(
            requests: mine,
            busy: _busy,
            onOpen: canAct ? _openChat : null,
            onDelete: canAct ? _deleteRequest : null,
            onRaise: canAct ? _raiseRequest : null,
          ),
          // 요청을 보냈으면 위 상자가 곧 내 응답이라 따로 알리지 않는다 (확정 시각은 마감 상자에)
          if (_liked || mine.isEmpty) ...[
            const SizedBox(height: 14),
            _MyAction(
              liked: _liked,
              deadline: deadline,
              anyRequest: requestCount > 0,
              busy: _busy,
              onLike: _like,
              onWithdraw: _withdrawLike,
            ),
          ],
        ],
        // 방장은 마감을 기다리지 않고 지금 정할 수 있다
        if (_session.isHost(myId) && !merging)
          // 2026-12-10 주황 글씨 한 줄이라 버튼인지 잘 안 보였다 → 상자 버튼
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: HostFinishButton(
              title: '의견 받기 지금 마치기',
              subtitle: '마감 전에 지금까지 낸 요청으로 바로 정해요',
              busy: _busy,
              onPressed: _finishNow,
            ),
          ),
      ],
    );
  }
}

/// 마감 상자 한 줄: "36분 남았어요 · 오늘 13:35 확정 | 응답 1/2명" (누가 무엇을 냈는지는 밝히지 않는다)
class _StatusBar extends StatelessWidget {
  /// null: 번개 모임 (마감 없음)
  final DateTime? deadline;
  final int responded;
  final int total;

  const _StatusBar({
    required this.deadline,
    required this.responded,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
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
              deadline == null
                  ? '번개 모임 · 방장이 마치면 확정'
                  : '${GroupService.timeLeftText(deadline!)} · ${formatDeadlineShort(deadline!)} 확정',
              style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary),
            ),
          ),
          const SizedBox(width: 8),
          Text('응답 $responded/$total명', style: AppText.caption),
        ],
      ),
    );
  }
}

/// 코스 아래: [AI에게 수정 요청하기]. 요청을 냈으면 테두리 상자 안에 내 요청 목록(순위·지우기)과 함께
class _RequestPanel extends StatelessWidget {
  final List<GroupRequest> requests;
  final bool busy;
  final VoidCallback? onOpen;
  final ValueChanged<GroupRequest>? onDelete;
  final ValueChanged<GroupRequest>? onRaise;

  const _RequestPanel({
    required this.requests,
    required this.busy,
    required this.onOpen,
    required this.onDelete,
    required this.onRaise,
  });

  @override
  Widget build(BuildContext context) {
    final full = requests.length >= GroupRequest.maxPerMember;
    final button = OutlinedButton.icon(
      onPressed: onOpen == null || busy ? null : onOpen,
      icon: const Icon(Icons.auto_awesome, size: 20),
      label: Text(full ? 'AI에게 수정 요청 고치기' : 'AI에게 수정 요청하기'),
      // 아래 [이대로 좋아요](PrimaryButton)와 같은 높이·글자 크기 (2026-12-10 사용자 요청)
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.textPrimary,
        side: const BorderSide(color: AppColors.divider),
        minimumSize: const Size.fromHeight(56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
    );
    if (requests.isEmpty) return button;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('내 수정 요청 ${requests.length}/${GroupRequest.maxPerMember}', style: AppText.bodyStrong),
          const SizedBox(height: 6),
          for (var i = 0; i < requests.length; i++)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Row(
                children: [
                  Container(
                    width: 20,
                    height: 20,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(color: AppColors.primarySoft, shape: BoxShape.circle),
                    child: Text(
                      '${i + 1}',
                      style: AppText.small.copyWith(color: AppColors.primaryDark, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(requests[i].summary, style: AppText.label.copyWith(fontWeight: FontWeight.w600)),
                        if (requests[i].text.isNotEmpty && requests[i].text != requests[i].summary)
                          Text(
                            '"${requests[i].text}"',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.small.copyWith(color: AppColors.textSecondary),
                          ),
                      ],
                    ),
                  ),
                  if (i > 0 && onRaise != null)
                    IconButton(
                      tooltip: '순서 올리기',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.arrow_upward_rounded, size: 18, color: AppColors.textSecondary),
                      onPressed: busy ? null : () => onRaise!(requests[i]),
                    ),
                  if (onDelete != null)
                    IconButton(
                      tooltip: '요청 지우기',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.textSecondary),
                      onPressed: busy ? null : () => onDelete!(requests[i]),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          button,
        ],
      ),
    );
  }
}

/// 아래쪽 내 응답: [이대로 좋아요] / 좋다고 함 + [취소]. (요청을 보냈으면 보이지 않는다)
class _MyAction extends StatelessWidget {
  final bool liked;

  /// null: 번개 모임 (마감 없음)
  final DateTime? deadline;

  /// 요청이 하나라도 있는지 (있으면 마감에 한 번에 합친다)
  final bool anyRequest;
  final bool busy;
  final VoidCallback onLike;
  final VoidCallback onWithdraw;

  const _MyAction({
    required this.liked,
    required this.deadline,
    required this.anyRequest,
    required this.busy,
    required this.onLike,
    required this.onWithdraw,
  });

  @override
  Widget build(BuildContext context) {
    final end = deadline;
    if (!liked) {
      final line = end == null
          ? (anyRequest ? '방장이 마치면 모두의 요청을 한 번에 합쳐 확정돼요' : '모두 좋아요를 누르거나 방장이 마치면 확정돼요')
          : (anyRequest
              ? '${formatDeadlineShort(end)}에 모두의 요청을 한 번에 합쳐 확정돼요'
              : '안 눌러도 ${formatDeadlineShort(end)}에 그대로 확정돼요');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            line,
            textAlign: TextAlign.center,
            style: AppText.caption,
          ),
          const SizedBox(height: 8),
          PrimaryButton(label: '이대로 좋아요', onPressed: busy ? null : onLike),
        ],
      );
    }
    // 확정 시각은 위 마감 상자에 있다
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '이대로 좋다고 했어요',
              textAlign: TextAlign.center,
              style: AppText.label.copyWith(color: AppColors.textPrimary),
            ),
          ),
          TextButton(
            onPressed: busy ? null : onWithdraw,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('취소'),
          ),
        ],
      ),
    );
  }
}

//// 채팅 한 줄 (내 말 또는 AI 답)
typedef _ChatLine = ({bool mine, String text});

/// 'AI에게 수정 요청하기' 창 (2026-12-07 → 2026-12-08 B안: AI가 묻고 칩으로 답하기).
/// - 어느 칸 → (식사) 음식 갈래 → 세부 / (활동) 대분류 → 하위 / (카페·술집) 바라는 것을 칩으로 고른다.
///   고른 값은 앱이 찾는 법과 맞는지 확인하는 법을 아는 값이라, 고른 종류에 맞는 곳만 후보로 둔다 ([GroupRecommendService.takePick]).
///   (전에는 말을 AI가 검색어로 바꿔서, 파스타를 바랐는데 돈가스집이 반영되는 일이 있었다)
/// - 활동 칩: 그 칸 시각에 대부분 닫아서 찾지 않는 것은 흐리게 (누르면 이유 한 줄), 하위에는 머무는 시간을 붙인다.
/// - 말로 해도 된다: AI가 칩 값으로 바꿔 "이렇게 알아들었어요"와 칩을 보여 주고, [이대로 남기기]를 눌러야 남긴다.
/// - 장소 이름·후보 카드·지도는 보여 주지 않는다. 답은 코드가 정한 한 줄. 반영된다고 약속하지 않는다.
/// - 이미 요청한 칸을 또 고르면 그 칸 요청을 새 것으로 바꾼다 (순위 그대로). 3개를 넘으면 받지 않는다.
class GroupRequestChatSheet extends StatefulWidget {
  /// 코스의 칸 (칸 칩)
  final List<String> slots;

  /// 칸 → 보이는 시간·도착 시각·칸 길이(분) ([GroupRecommendService.slotTimes]). 없으면 활동 칩을 흐리게 하지 않는다
  final Map<String, ({String range, DateTime at, int minutes})> times;

  /// 지금 내 요청 (저장할 때마다 다시 읽는다)
  final List<GroupRequest> Function() current;

  /// 칩으로 고른 요청 하나 받기 (고른 것, 이미 낸 내 요청, 말로 했으면 그 말)
  final Future<RequestTaken> Function(RequestPick pick, List<GroupRequest> existing, String text) take;

  /// 말 → 칩 값 ([GroupRecommendService.understandRequest])
  final Future<RequestUnderstanding> Function(String text) understand;

  /// 내 요청 저장 (성공하면 true)
  final Future<bool> Function(List<GroupRequest> requests) save;

  const GroupRequestChatSheet({
    super.key,
    required this.slots,
    this.times = const {},
    required this.current,
    required this.take,
    required this.understand,
    required this.save,
  });

  @override
  State<GroupRequestChatSheet> createState() => _GroupRequestChatSheetState();
}

class _GroupRequestChatSheetState extends State<GroupRequestChatSheet> {
  static const _askSlot = '어느 칸을 바꿀까요?';

  final TextEditingController _text = TextEditingController();
  final List<_ChatLine> _lines = [];
  bool _sending = false;

  /// 고른 칸 (null이면 칸부터 묻는다)
  String? _slot;

  /// 식사·활동에서 펼친 갈래
  String? _group;

  /// 말로 한 것을 칩 값으로 바꾼 것 ("이렇게 알아들었어요" 카드). [이대로 남기기]를 눌러야 남긴다
  List<RequestPick>? _proposal;

  /// 그 말 (요청에 함께 남긴다. 본인 화면에만 보인다)
  String _proposalText = '';

  /// 이번 창에서 저장한 내 요청 (부모 화면이 다시 그려지기 전에도 최신으로 쓴다)
  List<GroupRequest>? _saved;

  List<GroupRequest> get _requests => _saved ?? widget.current();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  static String _askValue(String slot) => switch (slot) {
        '식사' => '어떤 음식으로 바꿀까요?',
        '카페' => '어떤 카페로 바꿀까요?',
        '활동' => '어떤 활동으로 바꿀까요?',
        '술집' => '어떤 술집으로 바꿀까요?',
        _ => '어떻게 바꿀까요?',
      };

  bool _closed(String slot, String value) => RequestPick.closedAt(slot, value, widget.times[slot]?.at);

  /// 활동 하위의 머무는 시간 (예: '60~120분')
  static String _stay(String slot, String value) {
    final stay = RequestPick.stayOf(slot, value);
    if (stay == null) return '';
    return stay.$1 == stay.$2 ? '${stay.$1}분' : '${stay.$1}~${stay.$2}분';
  }

  /// 흐린 칩을 누르면: 그 시각에 대부분 닫아서 찾지 않는다고 한 줄
  void _tellClosed(String slot, String value) {
    final at = widget.times[slot]?.at;
    if (at == null) return;
    setState(() => _lines.add((mine: false, text: RequestReplies.closed(RequestPick(slot, value), at))));
  }

  void _chooseSlot(String slot) {
    setState(() {
      _lines
        ..add((mine: false, text: _askSlot))
        ..add((mine: true, text: slot));
      _slot = slot;
      _group = null;
    });
  }

  /// 칸 다음 칩: 세부가 있는 갈래는 펼치고, 없으면(샐러드·영화·카페·술집 값) 바로 남긴다
  void _chooseFirst(String value) {
    final slot = _slot;
    if (slot == null || _sending) return;
    if (_closed(slot, value)) {
      _tellClosed(slot, value);
      return;
    }
    if (RequestPick.kindsOf(slot, value).isEmpty) {
      _take([RequestPick(slot, value)]);
      return;
    }
    setState(() => _group = _group == value ? null : value);
  }

  /// 세부 칩 ('알아서'는 갈래 그대로)
  void _chooseKind(String value) {
    final slot = _slot;
    if (slot == null || _sending) return;
    if (_closed(slot, value)) {
      _tellClosed(slot, value);
      return;
    }
    _take([RequestPick(slot, value)]);
  }

  void _backToSlots() => setState(() {
        _slot = null;
        _group = null;
        _proposal = null;
      });

  /// 고른 것을 하나씩 받아 저장한다. 묻던 말과 내 답은 기록으로 남기고 다시 칸부터 묻는다.
  Future<void> _take(List<RequestPick> picks, {String text = ''}) async {
    if (picks.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      if (_proposal != null) {
        _lines.add((mine: false, text: '이렇게 알아들었어요: ${[for (final p in picks) '${p.slot} → ${p.phrase}'].join(', ')}'));
      } else if (_slot != null) {
        _lines.add((mine: false, text: _askValue(_slot!)));
      }
      _lines.add((mine: true, text: [for (final p in picks) p.phrase].join(', ')));
      _slot = null;
      _group = null;
      _proposal = null;
    });
    final replies = <String>[];
    try {
      for (final pick in picks) {
        final existing = _requests;
        final result = await widget.take(pick, existing, text);
        var reply = result.reply;
        if (result.added.isNotEmpty) {
          // 같은 칸은 새 것으로 바꾸고(순위 그대로), 새 칸은 뒤에 붙인다
          final next = [...existing];
          for (final r in result.added) {
            final at = next.indexWhere((x) => x.slot == r.slot);
            if (at >= 0) {
              next[at] = r.withPriority(next[at].priority);
            } else if (next.length < GroupRequest.maxPerMember) {
              next.add(r.withPriority(next.length + 1));
            }
          }
          final normalized = GroupRequest.normalized(next);
          if (await widget.save(normalized)) {
            _saved = normalized;
          } else {
            reply = '요청을 저장하지 못했어요. 잠시 뒤 다시 해 주세요.';
          }
        }
        if (reply.isNotEmpty) replies.add(reply);
      }
    } catch (e) {
      replies.add('요청을 받지 못했어요. 잠시 뒤 다시 해 주세요.');
    }
    if (!mounted) return;
    setState(() {
      for (final r in replies) {
        _lines.add((mine: false, text: r));
      }
      _sending = false;
    });
  }

  /// 말로 한 요청: AI가 칩 값으로 바꾼 것을 카드로 보여 준다 (바로 남기지 않는다)
  Future<void> _say() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _sending = true;
      _lines.add((mine: true, text: text));
      _text.clear();
      _proposal = null;
    });
    RequestUnderstanding? understood;
    try {
      understood = await widget.understand(text);
    } catch (e) {
      understood = null;
    }
    if (!mounted) return;
    // 바꿀 수 없는 칸(직접 고른 1번 가게)을 말한 요청은 받지 않는다 (2026-12-10 점검)
    final allowed = understood == null ? const <RequestPick>[] : [for (final p in understood.picks) if (widget.slots.contains(p.slot)) p];
    final onlyLocked = understood != null && understood.picks.isNotEmpty && allowed.isEmpty;
    setState(() {
      _sending = false;
      if (onlyLocked) {
        _lines.add((mine: false, text: '그 칸은 직접 고른 가게라 바꿀 수 없어요. 다른 칸을 말해 주세요'));
      } else if (understood != null && allowed.isNotEmpty) {
        _proposal = [...allowed];
        _proposalText = text;
        _slot = null;
        _group = null;
      } else {
        _lines.add((mine: false, text: understood?.structure == true ? RequestReplies.structure : RequestReplies.unclear));
      }
    });
  }

  /// 카드에서 세부를 고쳐 고르기
  void _refine(int index, String value) {
    final pick = _proposal![index];
    if (_closed(pick.slot, value)) {
      _tellClosed(pick.slot, value);
      return;
    }
    setState(() => _proposal![index] = RequestPick(pick.slot, value));
  }

  Widget _bubble(_ChatLine line) {
    if (line.mine) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 8, left: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppColors.primarySoft,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(line.text, style: AppText.body),
        ),
      );
    }
    // AI 답: 회색 글자에 작은 회색 아이콘
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, right: 32),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.auto_awesome, size: 14, color: AppColors.textSecondary),
          ),
          const SizedBox(width: 6),
          Expanded(child: Text(line.text, style: AppText.caption.copyWith(color: AppColors.textSecondary))),
        ],
      ),
    );
  }

  /// AI 질문 아래 칩 줄 (AI 글자와 같은 들여쓰기)
  Widget _chips(List<Widget> chips) => Padding(
        padding: const EdgeInsets.only(left: 20, bottom: 8),
        child: Wrap(spacing: 6, runSpacing: 6, children: chips),
      );

  /// 작은 회색 안내 (칩 위아래)
  Widget _note(String text) => Padding(
        padding: const EdgeInsets.only(left: 20, bottom: 6),
        child: Text(text, style: AppText.small.copyWith(color: AppColors.textSecondary)),
      );

  /// 활동 칸 시간 한 줄 (예: '20:40~22:00 · 80분 · 흐린 것은 그 시간에 대부분 닫아요')
  String _timeLine(String slot, Iterable<String> shown) {
    final time = widget.times[slot];
    if (slot != '활동' || time == null) return '';
    final anyClosed = shown.any((v) => _closed(slot, v));
    return [
      time.range.replaceAll(' ~ ', '~'),
      if (time.minutes > 0) '${time.minutes}분',
      if (anyClosed) '흐린 것은 그 시간에 대부분 닫아요',
    ].join(' · ');
  }

  /// 지금 묻는 것 (칸 → 갈래 → 세부)
  List<Widget> _question() {
    final slot = _slot;
    if (slot == null) {
      return [
        _bubble((mine: false, text: _askSlot)),
        _chips([
          for (final s in widget.slots) _PickChip(label: s, onTap: _sending ? null : () => _chooseSlot(s)),
        ]),
      ];
    }
    final first = RequestPick.firstChoices(slot);
    final group = _group;
    final kinds = group == null ? const <String>[] : RequestPick.kindsOf(slot, group);
    final time = _timeLine(slot, [...first, ...kinds]);
    return [
      _bubble((mine: false, text: _askValue(slot))),
      if (time.isNotEmpty) _note(time),
      _chips([
        for (final v in first)
          _PickChip(
            label: v,
            selected: v == group,
            dimmed: _closed(slot, v),
            onTap: _sending ? null : () => _chooseFirst(v),
          ),
      ]),
      if (group != null && kinds.isNotEmpty) ...[
        _note('$group 중에 특히?'),
        _chips([
          _PickChip(label: '알아서', onTap: _sending ? null : () => _chooseKind(group)),
          for (final k in kinds)
            _PickChip(
              label: k,
              mini: _stay(slot, k),
              dimmed: _closed(slot, k),
              onTap: _sending ? null : () => _chooseKind(k),
            ),
        ]),
      ],
      Padding(
        padding: const EdgeInsets.only(left: 12),
        child: TextButton(
          onPressed: _sending ? null : _backToSlots,
          style: TextButton.styleFrom(
            foregroundColor: AppColors.textSecondary,
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('다른 칸 고르기'),
        ),
      ),
    ];
  }

  /// "이렇게 알아들었어요" 카드: 칸 → 알아들은 것, 세부를 고쳐 고르는 칩, [이대로 남기기] [다시 고를게요]
  List<Widget> _proposalCard() {
    final picks = _proposal!;
    return [
      _bubble((mine: false, text: '이렇게 알아들었어요.')),
      Container(
        margin: const EdgeInsets.only(left: 20, bottom: 10),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        decoration: BoxDecoration(
          color: AppColors.background,
          border: Border.all(color: AppColors.divider),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < picks.length; i++) ..._proposalRow(i, picks[i]),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: _sending ? null : () => _take([..._proposal!], text: _proposalText),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 40),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      textStyle: AppText.label.copyWith(fontWeight: FontWeight.w700),
                    ),
                    child: const Text('이대로 남기기'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _sending ? null : _backToSlots,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.textPrimary,
                      side: const BorderSide(color: AppColors.divider),
                      minimumSize: const Size(0, 40),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      textStyle: AppText.label.copyWith(fontWeight: FontWeight.w600),
                    ),
                    child: const Text('다시 고를게요'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _proposalRow(int index, RequestPick pick) {
    final slot = pick.slot;
    final group = RequestPick.groupOf(slot, pick.value) ?? pick.value;
    final kinds = RequestPick.kindsOf(slot, group);
    // 식사·활동은 그 갈래의 세부, 카페·술집은 그 칸의 칩을 보여 주고 고쳐 고르게 한다
    final options = kinds.isNotEmpty
        ? [group, ...kinds]
        : (slot == '카페' || slot == '술집' ? RequestPick.firstChoices(slot) : const <String>[]);
    final time = _timeLine(slot, options);
    return [
      Text.rich(
        TextSpan(children: [
          TextSpan(text: slot),
          const TextSpan(text: '  →  ', style: TextStyle(color: AppColors.textTertiary)),
          TextSpan(text: group),
        ]),
        style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary),
      ),
      if (kinds.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text('$group 중에 특히?', style: AppText.small.copyWith(color: AppColors.textSecondary)),
      ],
      if (time.isNotEmpty) Text(time, style: AppText.small.copyWith(color: AppColors.textTertiary)),
      if (options.isNotEmpty) ...[
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final v in options)
              _PickChip(
                label: kinds.isNotEmpty && v == group ? '알아서' : v,
                keyValue: v,
                mini: _stay(slot, v),
                selected: v == pick.value,
                dimmed: _closed(slot, v),
                onTap: _sending ? null : () => _refine(index, v),
              ),
          ],
        ),
      ],
      const SizedBox(height: 10),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final requests = _requests;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                reverse: true,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('AI에게 수정 요청하기', style: AppText.title2),
                    const SizedBox(height: 4),
                    Text(
                      '칩을 누르거나 말로 해도 돼요 · 내 요청 ${requests.length}/${GroupRequest.maxPerMember} · 한 칸에 하나',
                      style: AppText.caption,
                    ),
                    if (requests.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      for (var i = 0; i < requests.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Text(
                            '${i + 1}. ${requests[i].summary}',
                            style: AppText.label.copyWith(color: AppColors.textPrimary),
                          ),
                        ),
                    ],
                    const SizedBox(height: 14),
                    for (final line in _lines) _bubble(line),
                    if (_sending)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 6),
                        child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    else if (_proposal != null)
                      ..._proposalCard()
                    else
                      ..._question(),
                  ],
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _text,
                      enabled: !_sending,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _say(),
                      decoration: InputDecoration(
                        hintText: '직접 말해도 돼요 (예: 카페는 디저트 맛집으로)',
                        hintStyle: const TextStyle(fontSize: 14, color: AppColors.textTertiary),
                        suffixIcon: IconButton(
                          tooltip: '보내기',
                          icon: const Icon(Icons.arrow_upward_rounded, color: AppColors.primary),
                          onPressed: _sending ? null : _say,
                        ),
                        filled: true,
                        fillColor: AppColors.surface,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                        disabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: const BorderSide(color: AppColors.primary, width: 1.4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    const _InfoLine(
                      text: RequestReplies.footer,
                      icon: Icons.group_outlined,
                      color: AppColors.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 요청 창의 칩 하나. 고른 것은 주황, 그 시각에 대부분 닫는 것은 흐리게 (눌러도 되고, 누르면 이유를 한 줄로 알린다).
/// [mini]: 칩 안 작은 회색 글자 (활동 하위의 머무는 시간)
class _PickChip extends StatelessWidget {
  final String label;
  final String mini;
  final bool selected;
  final bool dimmed;
  final VoidCallback? onTap;

  /// 테스트에서 찾는 값 (보이는 글자와 다를 때. 예: '알아서' 칩의 갈래 이름)
  final String? keyValue;

  const _PickChip({
    required this.label,
    this.mini = '',
    this.selected = false,
    this.dimmed = false,
    required this.onTap,
    this.keyValue,
  });

  static const _radius = BorderRadius.all(Radius.circular(999));

  @override
  Widget build(BuildContext context) {
    final color = dimmed
        ? AppColors.textTertiary
        : selected
            ? AppColors.primaryDark
            : AppColors.textPrimary;
    return Semantics(
      button: true,
      selected: selected,
      label: [label, if (mini.isNotEmpty) mini, if (dimmed) '그 시간에 대부분 닫음'].join(', '),
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('request-chip-${keyValue ?? label}'),
        onTap: onTap,
        borderRadius: _radius,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: dimmed
                ? AppColors.surfaceSubtle
                : selected
                    ? AppColors.primarySoft
                    : AppColors.background,
            borderRadius: _radius,
            border: Border.all(
              color: dimmed
                  ? AppColors.dividerSoft
                  : selected
                      ? AppColors.primary
                      : AppColors.divider,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: AppText.label.copyWith(color: color, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
              ),
              if (mini.isNotEmpty) ...[
                const SizedBox(width: 4),
                Text(mini, style: AppText.small.copyWith(color: dimmed ? AppColors.textTertiary : AppColors.textSecondary)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// 확정 뒤 결과: 바뀐 칸 + 요청마다 정리한 한 줄과 결과 (이름·원문 없이, 내 요청에만 '내 요청').
/// 내 요청은 맨 위에, 반영되지 않았으면 이유 한 줄을 바로 보여 준다 (2026-12-08 B안). 다른 사람 요청의 이유는
/// [이유 자세히 보기]를 누르면. 예전(12/03 ~ 12/07) 결과는 내 의견 한 줄로 보여 준다.
class GroupOpinionResults extends StatefulWidget {
  final GroupSession session;
  final String? myUserId;

  /// 내 요청 id (참여 기록의 requests에서). '내 요청' 표시에 쓴다
  final Set<String> myRequestIds;

  const GroupOpinionResults({super.key, required this.session, required this.myUserId, this.myRequestIds = const {}});

  @override
  State<GroupOpinionResults> createState() => _GroupOpinionResultsState();
}

class _GroupOpinionResultsState extends State<GroupOpinionResults> {
  bool _why = false;

  @override
  Widget build(BuildContext context) {
    final results = widget.session.opinionResults;
    final mine = widget.myRequestIds;
    // 2026-12-08 B안: 내 요청 결과를 맨 위에 (반영되지 않았으면 이유도 바로), 다른 사람 것은 그 아래
    final requestResults = [
      for (final r in results)
        if (r.isRequest && mine.contains(r.requestId)) r,
      for (final r in results)
        if (r.isRequest && !mine.contains(r.requestId)) r,
    ];
    if (requestResults.isEmpty) {
      // 예전 결과 (이름이 저장된 12/03 방식)
      final mine = results.where((r) => r.userId == widget.myUserId).firstOrNull;
      final changed = <String, GroupOpinionResult>{
        for (final r in results)
          if (r.isApplied) r.slot: r,
      };
      if (mine == null && changed.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final r in changed.values)
              _InfoLine(text: '의견으로 바뀐 곳 · ${r.slot}: ${r.from} → ${r.to}', icon: Icons.swap_horiz_rounded),
            if (mine != null) _InfoLine(text: '내 의견 · ${mine.message}', icon: Icons.chat_bubble_outline_rounded),
          ],
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('수정 요청 결과', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          for (final r in requestResults)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        r.isApplied ? Icons.check_circle_rounded : Icons.remove_circle_outline_rounded,
                        size: 16,
                        color: r.isApplied ? AppColors.primary : AppColors.textTertiary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: r.summary),
                              TextSpan(
                                text: '  ${r.shortOutcome}',
                                style: TextStyle(
                                  color: r.isApplied ? AppColors.primaryDark : AppColors.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          style: AppText.caption.copyWith(color: AppColors.textPrimary),
                        ),
                      ),
                      if (widget.myRequestIds.contains(r.requestId))
                        Container(
                          margin: const EdgeInsets.only(left: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text('내 요청', style: AppText.small.copyWith(color: AppColors.primaryDark)),
                        ),
                    ],
                  ),
                  if (!r.isApplied && (_why || mine.contains(r.requestId)))
                    Padding(
                      padding: const EdgeInsets.only(left: 22, top: 1),
                      child: Text(r.reason, style: AppText.small.copyWith(color: AppColors.textSecondary)),
                    ),
                ],
              ),
            ),
          if (requestResults.any((r) => !r.isApplied && !mine.contains(r.requestId)))
            TextButton(
              onPressed: () => setState(() => _why = !_why),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: AppColors.textSecondary,
              ),
              child: Text(_why ? '이유 접기' : '이유 자세히 보기'),
            ),
        ],
      ),
    );
  }
}

/// 아이콘 + 한 줄 안내 (기본은 주황 글씨, 은은한 안내는 회색)
class _InfoLine extends StatelessWidget {
  final String text;
  final IconData icon;
  final Color color;

  const _InfoLine({required this.text, required this.icon, this.color = AppColors.primaryDark});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 4),
          Expanded(child: Text(text, style: AppText.caption.copyWith(color: color))),
        ],
      ),
    );
  }
}

class _Box extends StatelessWidget {
  final Widget child;

  const _Box({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: child,
    );
  }
}

/// 확정 상자의 'AI가 이렇게 짠 이유' 띠 (2026-12-10 시안).
/// 의견을 합쳐 확정한 코스는 합칠 때 AI가 요약·사람별 이유를 다시 쓰고, 바꾼 칸을 '의견으로 바꾼 곳' 줄로 남긴다.
/// 의견 받기 때와 같은 띠와 창으로, 합친 뒤의 이유를 보여 준다.
class GroupConfirmedReasonBanner extends StatefulWidget {
  final GroupSession session;
  final GroupCandidate candidate;
  final String? myUserId;

  /// 테스트에서 계산 재료 읽기를 바꿀 때
  final Future<GroupConsensusState?> Function(String sessionId)? loadConsensus;

  const GroupConfirmedReasonBanner({
    super.key,
    required this.session,
    required this.candidate,
    required this.myUserId,
    this.loadConsensus,
  });

  /// 의견으로 바뀐 장소 이름 (확정 상자 목록에 '바뀜'을 붙인다)
  static Set<String> changedPlaces(GroupCandidate candidate) => {
        for (final r in GroupCourseReasons.reasonsOf(candidate))
          if (r.title == GroupCourseReasons.opinionSwapTitle && r.place != null) r.place!,
      };

  @override
  State<GroupConfirmedReasonBanner> createState() => _GroupConfirmedReasonBannerState();
}

class _GroupConfirmedReasonBannerState extends State<GroupConfirmedReasonBanner> {
  late final Future<GroupConsensusState?> _state =
      Future<GroupConsensusState?>.sync(() => (widget.loadConsensus ?? GroupService().loadConsensus)(widget.session.id))
          .then<GroupConsensusState?>((s) => s, onError: (Object e) {
    debugPrint('확정 코스 이유 재료 읽기 실패: $e');
    return null;
  });

  @override
  Widget build(BuildContext context) {
    final candidate = widget.candidate;
    final session = widget.session;
    final stops = [for (final s in candidate.stops) courseStopOf(s)];
    final walks = WalkInfo.estimateAll(stops);
    final rides = RideLegService.ridesOf(stops, session.transportMode, session.walkLimit);
    final cautions = GroupCourseReasons.cautionsOf(candidate);
    return FutureBuilder<GroupConsensusState?>(
      future: _state,
      builder: (context, snapshot) {
        final kept = snapshot.connectionState != ConnectionState.done
            ? const <String>[]
            : GroupKeptLine.items(
                state: snapshot.data,
                round: session.round,
                stops: candidate.stops,
                walkMinutes: [for (final w in walks) w?.minutes],
                rides: rides,
                walkLimit: session.walkLimit,
              );
        final reasons = GroupCourseReasons.reasonsOf(candidate, kept: kept, myUserId: widget.myUserId);
        return CourseReasonBanner(
          preview: GroupCourseReasons.preview(reasons),
          onTap: () => showCourseReasonsSheet(
            context,
            summary: candidate.summary,
            reasons: reasons,
            cautions: cautions,
          ),
        );
      },
    );
  }
}
