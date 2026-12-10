import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_colors.dart';
import '../models/group.dart';
import '../services/group_service.dart';
import '../services/invite_link_service.dart';
import '../services/screen_restore.dart';
import '../widgets/course_progress_view.dart';
import '../widgets/deadline_setting.dart';
import '../widgets/honoree_prompt.dart';
import '../widgets/invite_code_card.dart';
import '../widgets/meeting_info_card.dart';
import '../widgets/primary_button.dart';
import '../widgets/selectable_chip.dart';
import '../widgets/status_badge.dart';
import '../widgets/survey_wait_status.dart';
import '../widgets/wheel_time_picker.dart';
import 'group_opinion_section.dart';
import 'group_survey_screen.dart';
import 'group_vote_section.dart';
import 'home_screen.dart';
import 'location_search_screen.dart';
import '../utils/kst.dart';
import '../widgets/host_finish_button.dart';

/// 모임 대기실: 모임 정보, 초대 코드, 참여자 실시간 목록.
/// 방장은 날짜·시간·장소를 고치고 주인공을 지정할 수 있다.
class GroupLobbyScreen extends StatefulWidget {
  final String sessionId;

  const GroupLobbyScreen({super.key, required this.sessionId});

  @override
  State<GroupLobbyScreen> createState() => _GroupLobbyScreenState();
}

class _GroupLobbyScreenState extends State<GroupLobbyScreen> with RestorableScreen<GroupLobbyScreen> {
  final GroupService _groupService = GroupService();

  // 웹: 카톡·지도 앱에 다녀오는 사이 사파리가 페이지를 다시 열어도 이 모임으로 돌아오게 (services/screen_restore.dart)
  @override
  String get restoreKind => 'group';

  @override
  Map<String, dynamic> restoreData() => {'id': widget.sessionId};

  // 다시 그릴 때마다 구독을 새로 만들지 않도록 한 번만 만든다.
  late final Stream<GroupSession?> _sessionStream =
      _groupService.watchSession(widget.sessionId);
  late final Stream<List<GroupMember>> _membersStream =
      _groupService.watchMembers(widget.sessionId);

  // 자동 진행: 데이터가 바뀔 때와 30초마다(마감 시간 확인) 조건을 확인한다.
  GroupSession? _latestSession;
  List<GroupMember> _latestMembers = const [];
  Timer? _deadlineTimer;
  bool _advancing = false;
  DateTime? _retryAfter;
  String? _autoError;

  @override
  void initState() {
    super.initState();
    _deadlineTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _maybeAdvance(),
    );
    _loadHonoreeAnswered();
  }

  @override
  void dispose() {
    _deadlineTimer?.cancel();
    super.dispose();
  }

  void _onData(GroupSession? session, List<GroupMember> members) {
    _latestSession = session;
    _latestMembers = members;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeAdvance();
      // 주인공이 한 번이라도 정해졌으면 (친구 이름을 눌러 정했어도) 다시 묻지 않는다
      if (session?.honoreeId != null) _markHonoreeAnswered();
    });
  }

  // ── 주인공 묻기 (2026-12-08 주인공 지정 시안 D안, widgets/honoree_prompt.dart) ──
  // 친구가 한 명이라도 들어오면 방장에게 화면 안에서 한 번 묻고, 답하면 한 줄로 접는다 (모든 모임).
  // 전에는 축하할 날 모임에만 팝업이 저절로 떴고(G10), 나머지는 친구 이름을 누르는 방법을 말해 주지 않으면 몰랐다.

  /// 이 기기에서 방장이 주인공 물음에 답했는지 ([없어요]·고르기). 불러오기 전에는 null
  bool? _honoreeAnswered;

  /// 예전 팝업이 쓰던 열쇠를 그대로 쓴다 (이미 팝업으로 물어본 모임은 다시 묻지 않는다)
  String get _honoreeAskedKey => 'honoreeAsked:${widget.sessionId}';

  Future<void> _loadHonoreeAnswered() async {
    var answered = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      answered = prefs.getBool(_honoreeAskedKey) == true;
    } catch (e) {
      debugPrint('주인공 물음 기록 읽기 실패: $e');
    }
    if (!mounted) return;
    // 불러오는 사이 이미 답했으면 그대로 둔다
    setState(() => _honoreeAnswered = (_honoreeAnswered ?? false) || answered);
  }

  Future<void> _markHonoreeAnswered() async {
    if (_honoreeAnswered == true || !mounted) return;
    setState(() => _honoreeAnswered = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_honoreeAskedKey, true);
    } catch (e) {
      debugPrint('주인공 물음 기록 저장 실패: $e');
    }
  }

  /// [없어요]: 한 줄('주인공 없음 · 정하기')로 접는다
  void _skipHonoree() => _markHonoreeAnswered();

  /// [주인공 고르기]·주인공 줄: 고르기 팝업을 열고 고른 대로 저장한다
  Future<void> _chooseHonoree() async {
    if (_latestSession == null) return;
    final picked = await _pickHonoree(_latestMembers);
    if (picked == null || !mounted) return; // 팝업 밖을 눌러 그냥 닫음
    final session = _latestSession;
    // 팝업을 여는 사이 후보 만들기가 시작됐으면 바꾸지 않는다 (응답을 모을 때만 바꿀 수 있다)
    if (session == null || session.status != GroupStatus.collecting) return;
    _markHonoreeAnswered();
    final userId = picked == _noHonoree ? null : picked;
    if (session.honoreeId == userId) return;
    try {
      await _groupService.setHonoree(session.id, userId);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(groupErrorMessage(e))),
      );
    }
  }

  /// [_pickHonoree]에서 '주인공 없어요'를 눌렀을 때 돌려주는 값 (팝업 밖을 눌러 닫으면 null)
  static const _noHonoree = '';

  /// 주인공 고르기 팝업. 고른 사람의 userId, '주인공 없어요'면 [_noHonoree], 그냥 닫으면 null.
  /// 지금 주인공이 있으면 미리 골라 둔다.
  /// 2026-11-25 사용 테스트 G10: 팝업이 열린 뒤 들어온 친구도 보이게 참여자 목록을 실시간으로 받는다.
  /// (전에는 첫 친구가 들어온 순간의 목록이라, 그 뒤에 들어온 친구는 고를 수 없었다)
  Future<String?> _pickHonoree(List<GroupMember> members) {
    String? selected = _latestSession?.honoreeId;
    final changing = selected != null;
    final myId = _groupService.currentUserId;
    final membersStream = _groupService.watchMembers(widget.sessionId);

    return showDialog<String>(
      context: context,
      builder: (dialogContext) => StreamBuilder<List<GroupMember>>(
        stream: membersStream,
        initialData: members,
        builder: (context, snapshot) {
          final list = snapshot.data ?? members;
          return StatefulBuilder(
            builder: (dialogContext, setDialogState) {
              // 고른 친구가 그사이 나갔으면 고르지 않은 것으로 본다
              final current = list.any((m) => m.userId == selected) ? selected : null;
              return AlertDialog(
                title: Text(changing ? '주인공 바꾸기' : '오늘의 주인공이 있나요?'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '생일처럼 주인공이 있는 약속이면 골라 주세요.\n주인공 취향을 더 반영한 코스도 함께 추천해요.',
                      style: AppText.caption,
                    ),
                    const SizedBox(height: 8),
                    // 친구가 많이 들어와도 버튼이 화면 밖으로 밀리지 않게 목록만 스크롤
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final m in list)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                leading: Icon(
                                  current == m.userId ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                                  color: current == m.userId ? AppColors.primary : AppColors.textTertiary,
                                ),
                                title: Text(m.userId == myId ? '${m.nickname} (나)' : m.nickname, style: AppText.body),
                                onTap: () => setDialogState(() => selected = m.userId),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '친구가 더 들어오면 여기에 바로 보여요. 정한 뒤에도 바꿀 수 있어요',
                      style: AppText.small.copyWith(color: AppColors.textSecondary),
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(_noHonoree),
                    child: const Text('주인공 없어요'),
                  ),
                  TextButton(
                    onPressed: current == null ? null : () => Navigator.of(dialogContext).pop(current),
                    child: const Text('지정'),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _maybeAdvance() async {
    final session = _latestSession;
    if (session == null || _advancing || !mounted) return;
    if (_retryAfter != null && DateTime.now().isBefore(_retryAfter!)) return;

    _advancing = true;
    try {
      await _groupService.advanceIfReady(session, _latestMembers);
      if (_autoError != null && mounted) setState(() => _autoError = null);
    } catch (e) {
      // 실패하면 1분 뒤에 다시 시도한다. (장소 검색 실패 등)
      _retryAfter = DateTime.now().add(const Duration(minutes: 1));
      if (mounted) setState(() => _autoError = groupErrorMessage(e));
    } finally {
      _advancing = false;
    }
  }

  /// 홈 탭으로: 쌓인 화면을 모두 닫고 하단 탭을 홈(0번)으로 (HomeScreen.tabRequest)
  void _goHome() {
    Navigator.of(context).popUntil((route) => route.isFirst);
    HomeScreen.tabRequest.value = 0;
  }

  void _openSurvey() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GroupSurveyScreen(sessionId: widget.sessionId),
      ),
    );
  }

  bool _finishingSurvey = false;

  /// 2026-12-09 번개 모임 방장: 다 모이지 않아도 지금까지 응답한 사람 기준으로 코스를 만든다
  Future<void> _finishSurveyNow(GroupSession session, List<GroupMember> members) async {
    // 마치기로 한 방장 자신은 기다리는 사람으로 세지 않는다 (2026-12-10)
    final waiting = [
      for (final m in members)
        if (!m.isCompleted && m.userId != _groupService.currentUserId) m.nickname,
    ];
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('응답 받기를 마치고 코스를 만들까요?'),
        content: Text(
          '${waiting.isEmpty ? '' : '아직 ${waiting.join(', ')}님이 응답하지 않았어요. '}'
          '지금까지 응답한 사람의 취향으로 코스를 짜요.',
          style: AppText.body,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('취소')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('코스 만들기')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _finishingSurvey = true);
    try {
      await _groupService.finishSurveyNow(session.id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('코스를 만들지 못했어요.\n${groupErrorMessage(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _finishingSurvey = false);
    }
  }

  /// 아래 버튼: 응답 전이면 '내 취향 입력하기', 응답 후면 '내 응답 수정하기'.
  /// 번개 모임(마감 없음)이면 방장에게 '응답 마치고 코스 만들기'도 (한 명 이상 응답했을 때, 2026-12-09)
  Widget _bottomButton(GroupSession? session, List<GroupMember> members) {
    if (session == null || session.status != GroupStatus.collecting) {
      return const SizedBox.shrink();
    }

    final me = members
        .where((m) => m.userId == _groupService.currentUserId)
        .firstOrNull;
    if (me == null) return const SizedBox.shrink();
    final hostFinish = session.isFlash && session.isHost(me.userId);
    final anyResponse = members.any((m) => m.isCompleted);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PrimaryButton(
              label: me.isCompleted ? '내 응답 수정하기' : '내 취향 입력하기',
              outlined: me.isCompleted,
              onPressed: _openSurvey,
            ),
            if (hostFinish) ...[
              // 2026-12-10 주황 글씨 한 줄이라 버튼인지 잘 안 보였다 → 상자 버튼
              const SizedBox(height: 12),
              HostFinishButton(
                title: '응답 마치고 코스 만들기',
                subtitle: anyResponse ? '다 모이지 않아도 지금까지 응답한 사람으로 짜요' : '한 명 이상 응답하면 마칠 수 있어요',
                busy: _finishingSurvey,
                onPressed: anyResponse ? () => _finishSurveyNow(session, members) : null,
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<GroupSession?>(
      stream: _sessionStream,
      builder: (context, sessionSnapshot) {
        final session = sessionSnapshot.data;

        return StreamBuilder<List<GroupMember>>(
          stream: _membersStream,
          builder: (context, membersSnapshot) {
            final members = membersSnapshot.data ?? const <GroupMember>[];
            final error = sessionSnapshot.error ?? membersSnapshot.error;
            _onData(session, members);

            return Scaffold(
              appBar: AppBar(
                leading: IconButton(
                  icon: const Icon(Icons.arrow_back_ios_new, size: 18),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                title: Text(session?.title ?? '모임'),
                // 2026-11-24 버그 점검 M31: 여러 화면을 거쳐 와도 한 번에 홈으로
                actions: [
                  IconButton(
                    tooltip: '홈으로',
                    icon: const Icon(Icons.home_outlined),
                    onPressed: _goHome,
                  ),
                ],
              ),
              // 2026-11-26: 모두 투표했는데 과반이 없으면 투표 영역 위쪽 상자 대신 팝업으로 알린다
              body: VoteStallPopup(
                session: error == null ? session : null,
                members: members,
                child: error != null
                    ? Center(child: Text(groupErrorMessage(error)))
                    : session == null
                        // 받아 왔는데 없으면 방장이 모임을 삭제한 것
                        ? sessionSnapshot.connectionState == ConnectionState.waiting
                            ? const Center(child: CircularProgressIndicator())
                            : const Center(child: Text('방장이 이 모임을 삭제했어요', style: AppText.body))
                        // 후보 코스를 만드는 동안은 대기실 대신 '만드는 중' 화면 전체를 보여 준다.
                        // 다 만들어지면(투표 시작) 저절로 대기실로 돌아온다.
                        // 2026-12-10: 만들기가 실패해 곧 다시 만들 때도 같은 화면을 이어서 보여 준다 (대기실로 잠깐 돌아갔다가
                        // 0%부터 다시 나오면 '두 번씩 나온다'고 보였다)
                        : session.status == GroupStatus.generating || session.retryingGenerate
                            ? SafeArea(child: GroupCourseBuildingView(startedAt: session.generatingAt))
                            // 2026-12-10 시안 A안: 의견을 합치는 동안도 코스 밑 작은 상자 대신 같은 모양의 화면 전체.
                            // 확정되면 저절로 확정 화면으로 넘어간다
                            : session.status == GroupStatus.voting && session.opinionFlow && session.mergingAt != null
                                ? SafeArea(child: GroupOpinionMergingView(startedAt: session.mergingAt))
                                : _LobbyBody(
                                    session: session,
                                    members: members,
                                    groupService: _groupService,
                                    autoError: _autoError,
                                    honoreeAnswered: _honoreeAnswered,
                                    onPickHonoree: _chooseHonoree,
                                    onSkipHonoree: _skipHonoree,
                                  ),
              ),
              bottomNavigationBar: _bottomButton(session, members),
            );
          },
        );
      },
    );
  }
}

class _LobbyBody extends StatelessWidget {
  final GroupSession session;
  final List<GroupMember> members;
  final GroupService groupService;

  /// 자동 진행(후보 만들기 등) 중 난 오류
  final String? autoError;

  /// 이 기기에서 방장이 주인공 물음에 답했는지 (불러오기 전에는 null)
  final bool? honoreeAnswered;

  /// [주인공 고르기]·주인공 줄을 눌렀을 때 (고르기 팝업)
  final VoidCallback onPickHonoree;

  /// 주인공 물음에 [없어요]
  final VoidCallback onSkipHonoree;

  const _LobbyBody({
    required this.session,
    required this.members,
    required this.groupService,
    this.autoError,
    this.honoreeAnswered,
    required this.onPickHonoree,
    required this.onSkipHonoree,
  });

  bool get _isHost => session.isHost(groupService.currentUserId);

  bool get _isVoting => session.status == GroupStatus.voting;

  /// 상태별 안내/투표/결과 영역
  Widget _statusSection(BuildContext context) {
    switch (session.status) {
      case GroupStatus.collecting:
        // 2026-12-08 대기실 가독성 B안: 세 줄 안내 상자 → 마감 상자 한 줄 + 안내 띠 한 줄 (누르면 규칙 창).
        // 문구 규칙(강제 마감 H6·G7, 방장 마감 뒤 2명)은 SurveyWaitInfo에 그대로 옮겼다.
        return SurveyWaitSection(session: session, members: members);
      case GroupStatus.generating:
        return const _Notice(
          icon: Icons.hourglass_top,
          text: '모두의 취향을 모아 코스를 만들고 있어요...',
          loading: true,
        );
      // 2026-12-03 최종 방식: 코스 1개에 각자 의견([좋아요]/[한 칸 바꾸기])을 내고 마감에 한 번 합친다
      case GroupStatus.voting when session.opinionFlow:
        return GroupOpinionSection(
          session: session,
          members: members,
          myUserId: groupService.currentUserId,
        );
      case GroupStatus.voting:
        // 2026-11-25 사용 테스트 G8: 과반 코스가 있어도 주인공이 아직 투표하지 않았으면 기다린다고 알린다
        final honoree = GroupService.honoreeToWaitFor(session, members);
        final vote = GroupVoteSection(
          session: session,
          members: members,
          myUserId: groupService.currentUserId,
          onSubmit: (choices) => groupService.submitVotes(
            sessionId: session.id,
            round: session.round,
            choices: choices,
          ),
        );
        if (honoree == null) return vote;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Notice(
              icon: Icons.cake_outlined,
              text: honoree.userId == groupService.currentUserId
                  ? '과반이 괜찮다고 한 코스가 있어요. 주인공인 내가 투표하면 바로 확정돼요.'
                  : '과반이 괜찮다고 한 코스가 있어요. 주인공 ${honoree.nickname}님이 투표하면 바로 확정돼요.',
            ),
            const SizedBox(height: 14),
            vote,
          ],
        );
      case GroupStatus.confirmed:
        return GroupConfirmedSection(
          session: session,
          members: members,
          myUserId: groupService.currentUserId,
        );
      case GroupStatus.cancelled:
        return const _Notice(
          icon: Icons.event_busy,
          text: '응답 마감까지 응답한 사람이 없어 모임이 취소됐어요.',
        );
    }
  }

  Future<void> _copy(BuildContext context, String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$label 복사되었어요'), duration: const Duration(seconds: 1)),
    );
  }

  /// 폰 공유 창 (카카오톡·문자 등). 친구나 단톡방을 고르면 초대 메시지가 바로 간다.
  Future<void> _share(String title, String message) =>
      SharePlus.instance.share(ShareParams(text: message, subject: title));

  static const _shareChannel = MethodChannel('course_app/share');

  /// 카카오톡 초대: 먼저 "참여하기" 버튼이 있는 카드로 보낸다 (누르면 앱이 열려 바로 참여, invite_link_service.dart).
  /// 카드가 안 되면(키 해시 미등록 등) 글을 카카오톡으로 바로 보내고,
  /// 카카오톡이 없거나(에뮬레이터 등) 안드로이드가 아니면 폰 공유 창을 연다. (MainActivity.kt)
  Future<void> _shareToKakao(String title, String message) async {
    final card = InviteLinkService.inviteTemplate(
      title: session.title,
      schedule: formatGroupSchedule(session.date, session.startTime, session.durationHours),
      place: session.meetingLocation?.displayName,
      code: session.inviteCode,
    );
    if (await InviteLinkService.shareCard(card)) return;

    var sent = false;
    try {
      sent = await _shareChannel.invokeMethod<bool>('shareToKakaoTalk', {'text': message}) ?? false;
    } catch (e) {
      debugPrint('카카오톡으로 바로 보내기 실패, 공유 창으로: $e');
    }
    if (!sent) await _share(title, message);
  }

  /// 문자 앱을 바로 열고 초대 메시지를 미리 채운다. 받는 사람만 고르면 된다.
  /// (문자 앱을 못 열면 공유 창으로 대신)
  Future<void> _sendSms(String title, String message) async {
    // 웹은 아이폰에서도 열린다: 아이폰 문자 앱은 'sms:?body='의 본문을 버릴 때가 있어 둘 다 읽는 'sms:?&body='로 (2026-12-09)
    final uri = Uri.parse('sms:?${kIsWeb ? '&' : ''}body=${Uri.encodeComponent(message)}');
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('문자 앱 열기 실패, 공유 창으로: $e');
    }
    if (!opened) await _share(title, message);
  }

  Future<void> _editSchedule(BuildContext context) async {
    final result = await showModalBottomSheet<_ScheduleEdit>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ScheduleEditSheet(session: session),
    );

    if (result == null) return;

    try {
      await groupService.updateSchedule(
        sessionId: session.id,
        date: result.date,
        startTime: result.startTime,
        durationHours: result.durationHours,
        meetingLocation: result.location,
        expectedCount: result.expectedCount,
        deadline: result.deadline,
        voteDeadline: result.voteDeadline,
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('수정하지 못했어요.\n${groupErrorMessage(e)}')),
      );
    }
  }

  Future<void> _toggleHonoree(BuildContext context, GroupMember member) async {
    final isHonoree = session.honoreeId == member.userId;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isHonoree ? '주인공 해제' : '주인공으로 지정'),
        content: Text(
          isHonoree
              ? '${member.nickname}님을 주인공에서 해제할까요?'
              : '${member.nickname}님을 주인공으로 지정할까요?\n코스를 만들 때 취향이 2배로 반영돼요.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(isHonoree ? '해제' : '지정'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      await groupService.setHonoree(session.id, isHonoree ? null : member.userId);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(groupErrorMessage(e))),
      );
    }
  }

  /// 참여자 제목 아래 '주인공' 칸 (widgets/honoree_prompt.dart)
  List<Widget> _honoreePrompt() {
    // 주인공이 그사이 모임을 나갔으면 정하지 않은 것으로 본다
    final honoree = members.where((m) => m.userId == session.honoreeId).firstOrNull;
    final collecting = session.status == GroupStatus.collecting;
    final mode = HonoreePrompt.modeFor(
      isHost: _isHost,
      collecting: collecting,
      hasHonoree: honoree != null,
      memberCount: members.length,
      answered: honoreeAnswered,
    );
    if (mode == HonoreePromptMode.hidden) return const [];
    final isMe = honoree != null && honoree.userId == groupService.currentUserId;
    return [
      const SizedBox(height: 8),
      HonoreePrompt(
        mode: mode,
        honoreeName: honoree == null ? null : (isMe ? '${honoree.nickname} (나)' : honoree.nickname),
        canEdit: _isHost && collecting,
        onPick: onPickHonoree,
        onNone: onSkipHonoree,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    // 의견 받기(2026-12-03 최종 방식)는 설문을 낸 사람 + 의견을 낸 사람을 센다. 예전 투표는 투표 대상.
    final opinions = _isVoting && session.opinionFlow;
    final voters = opinions ? session.opinionVotersAmong(members) : session.votersAmong(members);
    bool doneOf(GroupMember m) => opinions
        ? m.respondedIn(session.round)
        : _isVoting
            ? m.votesIn(session.round) != null
            : m.isCompleted;
    final stepName = opinions ? '의견' : '투표';
    final inviteMessage = [
      'Co:urse에서 "${session.title}" 코스를 같이 정해요!',
      '',
      '📅 ${formatGroupSchedule(session.date, session.startTime, session.durationHours)}',
      if (session.meetingLocation != null) '📍 ${session.meetingLocation!.displayName}',
      '',
      '앱에서 [친구들과 함께 코스 만들기 → 초대 코드로 참여]를 누르고',
      '초대 코드 ${session.inviteCode} 를 입력해 주세요.',
      '',
      '앱이 없으면(아이폰 등) 여기서 바로 참여:',
      InviteLinkService.webInviteUrl(session.inviteCode),
    ].join('\n');

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      children: [
        // 약속 정보 (방장은 확정·취소 전까지 고칠 수 있다).
        // 의견 받기 대기실에서는 접어 둔다 (2026-12-08 가독성 C안: 코스가 먼저 보이게, [자세히]로 편다)
        // 취향 응답을 모으는 대기실도 접는다 (같은 날 대기실 가독성 B안, 마감은 아래 마감 상자에)
        MeetingInfoCard(
          session: session,
          compact: opinions || session.status == GroupStatus.collecting,
          onEdit: _isHost &&
                  session.status != GroupStatus.confirmed &&
                  session.status != GroupStatus.cancelled
              ? () => _editSchedule(context)
              : null,
        ),
        const SizedBox(height: 14),

        if (autoError != null) ...[
          _Notice(icon: Icons.error_outline, text: autoError!),
          const SizedBox(height: 14),
        ],
        _statusSection(context),
        const SizedBox(height: 14),

        // 초대 코드: 취향을 모으는 동안만 보인다. 후보가 나온 뒤(투표·확정)에는 숨긴다.
        // (코드를 이미 받은 친구는 그 뒤에도 코드로 들어올 수 있다)
        // 2026-12-09 A안: 코드를 가운데에 크게, 아래 한 줄에 [복사] [카카오톡] [문자] (InviteCodeCard)
        if (session.status == GroupStatus.collecting) ...[
          InviteCodeCard(
            code: session.inviteCode,
            onKakao: () => _shareToKakao(session.title, inviteMessage),
            onSms: () => _sendSms(session.title, inviteMessage),
            onCopy: () => _copy(context, session.inviteCode, '초대 코드가'),
          ),
          const SizedBox(height: 20),
        ] else
          // 초대 코드가 없을 때도 참여자 목록 위 간격은 20 (위 14 + 6)
          const SizedBox(height: 6),

        // 참여자
        // 2026-11-24 버그 점검 M16: 투표는 투표 대상(설문을 낸 사람 + 투표한 사람)만 센다
        // 2026-12-08 대기실 가독성 B안: 응답을 모을 때는 응답 수가 위 마감 상자와 친구마다의 배지에 있어서 제목엔 인원만
        Text(
          _isVoting
              ? '참여한 친구 ${members.length}명 · $stepName '
                  '${voters.where(doneOf).length}/${voters.length}'
              : session.status == GroupStatus.collecting
                  ? '참여한 친구 ${members.length}/${session.expectedCount}명'
                  : '참여한 친구 ${members.length}/${session.expectedCount}명 · 응답 '
                      '${members.where((m) => m.isCompleted).length}/${members.length}',
          style: AppText.headline,
        ),
        // 주인공 (2026-12-08 D안): 친구가 들어오면 방장에게 한 번 묻고, 답하면 한 줄로 접는다.
        // (친구 이름을 눌러 정하는 방법도 그대로 둔다)
        ..._honoreePrompt(),
        const SizedBox(height: 8),
        for (final member in members)
          _MemberTile(
            member: member,
            isMe: member.userId == groupService.currentUserId,
            // 방장이 나가면 다른 사람에게 넘어가므로, 참여 기록의 isHost가 아니라 지금 모임의 방장으로 표시한다.
            isHost: session.isHost(member.userId),
            isHonoree: session.honoreeId == member.userId,
            done: doneOf(member),
            doneLabel: _isVoting ? '$stepName 완료' : '응답 완료',
            // 설문을 안 낸 사람은 투표(의견)해도 되지만, 안 해도 기다리지 않는다
            pendingLabel: _isVoting ? (voters.contains(member) ? '$stepName 전' : '설문 안 함') : '응답 전',
            showStatus: session.status != GroupStatus.confirmed,
            onTap: _isHost && session.status == GroupStatus.collecting
                ? () => _toggleHonoree(context, member)
                : null,
          ),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool loading;

  const _Notice({required this.icon, required this.text, this.loading = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          loading
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(icon, size: 18, color: AppColors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: AppText.caption.copyWith(color: AppColors.textPrimary, height: 1.5)),
          ),
        ],
      ),
    );
  }
}

class _MemberTile extends StatelessWidget {
  final GroupMember member;
  final bool isMe;
  final bool isHost;
  final bool isHonoree;
  final bool done;
  final String doneLabel;
  final String pendingLabel;
  final bool showStatus;
  final VoidCallback? onTap;

  const _MemberTile({
    required this.member,
    required this.isMe,
    required this.isHost,
    required this.isHonoree,
    required this.done,
    required this.doneLabel,
    required this.pendingLabel,
    required this.showStatus,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: isHost ? AppColors.primarySoft : AppColors.surface,
              child: Text(
                member.nickname.isEmpty ? '?' : member.nickname.substring(0, 1),
                style: AppText.bodyStrong.copyWith(
                  color: isHost ? AppColors.primaryDark : AppColors.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    isMe ? '${member.nickname} (나)' : member.nickname,
                    style: AppText.bodyStrong,
                  ),
                  if (isHost) const _Badge(label: '방장'),
                  // 이모지 대신 별 아이콘 (앱 화면에는 이모지를 쓰지 않는다)
                  if (isHonoree) const _Badge(label: '주인공', icon: Icons.star_rounded),
                ],
              ),
            ),
            if (showStatus)
              StatusBadge(label: done ? doneLabel : pendingLabel, done: done),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String label;
  final IconData? icon;

  const _Badge({required this.label, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: AppColors.primaryDark),
            const SizedBox(width: 2),
          ],
          Text(
            label,
            style: AppText.small.copyWith(fontWeight: FontWeight.w600, color: AppColors.primaryDark),
          ),
        ],
      ),
    );
  }
}

class _ScheduleEdit {
  final DateTime date;
  final TimeOfDay startTime;
  final int durationHours;
  final SelectedLocation? location;
  final int expectedCount;
  final DateTime? deadline;
  final DateTime? voteDeadline;

  const _ScheduleEdit(
    this.date,
    this.startTime,
    this.durationHours,
    this.location,
    this.expectedCount,
    this.deadline,
    this.voteDeadline,
  );
}

/// 방장용: 날짜·시간·장소 수정 시트
class _ScheduleEditSheet extends StatefulWidget {
  final GroupSession session;

  const _ScheduleEditSheet({required this.session});

  @override
  State<_ScheduleEditSheet> createState() => _ScheduleEditSheetState();
}

class _ScheduleEditSheetState extends State<_ScheduleEditSheet> {
  late DateTime _date = widget.session.date;
  late TimeOfDay _startTime = widget.session.startTime;
  late int _durationHours = widget.session.durationHours;
  late SelectedLocation? _location = widget.session.meetingLocation;
  late int _expectedCount = widget.session.expectedCount;
  late bool _deadlineEnabled = widget.session.deadline != null;
  // 2026-11-25 사용 테스트 G7: 꺼 둔 마감을 다시 켤 때의 기본값은 모임 만들기와 같은 규칙 (GroupService.defaultDeadlines)
  late DateTime _deadline = widget.session.deadline ??
      GroupService.surveyDeadline(widget.session.meetingStart, voteOn: widget.session.voteDeadlineEnabled);
  late bool _voteDeadlineEnabled = widget.session.voteDeadlineEnabled;
  late DateTime _voteDeadline = widget.session.voteDeadline ?? _defaultVote(Kst.now());

  /// 2026-11-24 버그 점검 M18·M19: 방장이 바꾼 마감만 확인한다 (그대로 둔 지난 마감은 예전처럼 남긴다).
  /// 다른 마감·약속 시간 때문에 마감을 옮겼으면 그 칸 아래에 알리고, 저장할 때 문제가 있으면 시트 안에 알린다.
  bool _deadlineTouched = false;
  bool _voteTouched = false;
  String? _deadlineNotice;
  String? _voteNotice;
  String? _error;

  DateTime get _meetingStart =>
      DateTime(_date.year, _date.month, _date.day, _startTime.hour, _startTime.minute);

  bool get _collecting => widget.session.status == GroupStatus.collecting;

  /// 두 번째 마감 이름: 예전 투표 방식으로 투표 중인 모임만 '투표', 나머지(새 방식·아직 응답 모으는 중)는 '의견' (2026-12-03)
  String get _voteName =>
      widget.session.status == GroupStatus.voting && !widget.session.opinionFlow ? '투표' : '의견';

  /// 약속 시각을 바꿨는지 (바꿨으면 지금부터 응답 받을 시간을 다시 센다. H6)
  bool get _moved => _meetingStart != widget.session.meetingStart;

  /// 마감을 잴 때의 '약속을 정한 때': 바꿨으면 지금, 아니면 처음 정한 때 (번개 모임인지 가린다, 2026-12-09)
  DateTime? get _since => _moved ? Kst.now() : widget.session.scheduleSetAt;

  /// 번개 모임(약속까지 30분 안에 정함)이면 마감 칸을 감춘다 (마감 없이 방장이 마친다)
  bool get _flash => isFlashMeeting(_meetingStart, since: _since);

  /// 약속까지 40분이 안 남아 40분 남은 약속처럼 마감을 재면 '약속 n분 전' 이름표 대신 시각만 보인다
  bool get _near => deadlineAnchorFor(_meetingStart, since: _since) != _meetingStart;

  /// 투표 마감 기본값: 응답을 모으는 중이고 응답 마감이 남아 있으면 그 마감부터, 아니면 지금부터 (만들 때와 같은 규칙, G7)
  DateTime _defaultVote(DateTime now) {
    final from = _collecting && _deadlineEnabled && _deadline.isAfter(now) ? _deadline : now;
    return GroupService.defaultVoteDeadline(from, _meetingStart, since: _since);
  }

  Future<void> _pickDate() async {
    final now = Kst.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date.isBefore(now) ? now : _date,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(() {
        _date = picked;
        _fitDeadlines();
      });
    }
  }

  Future<void> _pickTime() async {
    final picked = await showWheelTimePicker(
      context: context,
      initialTime: _startTime,
      title: '시작 시간',
      date: _date,
    );
    if (picked != null) {
      setState(() {
        _startTime = picked;
        _fitDeadlines();
      });
    }
  }

  /// 약속 시각이 바뀌어 마감이 고를 수 있는 범위를 벗어나면 기본값으로 옮기고 알린다 (만들 때와 같은 규칙)
  /// 2026-11-25 사용 테스트 G7: 범위는 순서 규칙만 (응답 마감 ~ 약속 20분 전(투표 마감을 끄면 40분 전),
  /// 투표 마감은 응답 마감 10분 뒤 ~ 약속 10분 전). 옮길 때는 모임 만들기와 같은 기본값.
  void _fitDeadlines() {
    _error = null;
    final now = Kst.now();
    if (_collecting && _deadlineEnabled) {
      final latest = GroupService.surveyLatest(_meetingStart, voteOn: _voteDeadlineEnabled, since: _since);
      if (!_deadline.isAfter(now) || _deadline.isAfter(latest)) {
        _deadline = GroupService.surveyDeadline(_meetingStart, now: now, voteOn: _voteDeadlineEnabled);
        _deadlineTouched = true;
        _deadlineNotice = '약속 시간에 맞춰 응답 마감을 ${deadlineWithRo(_deadline)} 옮겼어요';
      }
    }
    if (_voteDeadlineEnabled) {
      final floor = _collecting && _deadlineEnabled ? _deadline.add(GroupService.deadlineGap) : null;
      if (!_voteDeadline.isAfter(now) ||
          _voteDeadline.isAfter(GroupService.voteLatest(_meetingStart, since: _since)) ||
          (floor != null && _voteDeadline.isBefore(floor))) {
        _voteDeadline = _defaultVote(now);
        _voteTouched = true;
        _voteNotice = '약속 시간에 맞춰 $_voteName 마감을 ${deadlineWithRo(_voteDeadline)} 옮겼어요';
      }
    }
  }

  /// 저장: 약속 시각·바꾼 마감을 확인하고, 문제가 있으면 시트 안에 알린다.
  void _save() {
    final now = Kst.now();
    final survey = _collecting && _deadlineEnabled ? _deadline : null;
    String? problem = _moved ? GroupService.meetingStartProblem(_meetingStart, now: now) : null;
    // 번개 모임은 마감이 없어서 마감은 확인하지 않는다 (2026-12-09)
    final flash = _flash;
    if (problem == null && !flash && _deadlineTouched && survey != null) {
      problem = GroupService.deadlineProblem(
        meetingStart: _meetingStart,
        survey: survey,
        voteOn: _voteDeadlineEnabled,
        now: now,
      );
    }
    // G7: 투표 마감을 끄면 투표는 약속 30분 전에 끝나서, 그대로 둔 응답 마감도 그보다 10분 앞(약속 40분 전)이어야 한다
    if (problem == null &&
        !flash &&
        survey != null &&
        !_voteDeadlineEnabled &&
        survey.isAfter(GroupService.surveyLatest(_meetingStart, voteOn: false, since: _since))) {
      problem = GroupService.deadlineProblem(meetingStart: _meetingStart, survey: survey, voteOn: false, now: now);
    }
    if (problem == null && !flash && (_voteTouched || _moved) && _voteDeadlineEnabled) {
      problem = GroupService.deadlineProblem(meetingStart: _meetingStart, vote: _voteDeadline, now: now);
      if (problem == null && survey != null && _voteDeadline.isBefore(survey.add(GroupService.deadlineGap))) {
        problem = GroupService.voteOrderProblem;
      }
    }
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    Navigator.of(context).pop(
      _ScheduleEdit(
        _date,
        _startTime,
        _durationHours,
        _location,
        _expectedCount,
        _deadlineEnabled && !flash ? _deadline : null,
        _voteDeadlineEnabled && !flash ? _voteDeadline : null,
      ),
    );
  }

  Future<void> _pickPlace() async {
    final picked = await Navigator.of(context).push<SelectedLocation>(
      MaterialPageRoute(builder: (_) => const LocationSearchScreen()),
    );
    if (picked != null && mounted) setState(() => _location = picked);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        // 마감 안내 줄이 늘어서 작은 화면에서도 넘치지 않게 스크롤
        child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('약속 정보 수정', style: AppText.title3),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.calendar_today_outlined),
              title: Text(formatGroupSchedule(_date, _startTime, _durationHours)),
              subtitle: const Text('날짜를 바꾸려면 누르세요'),
              onTap: _pickDate,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule),
              title: Text('시작 ${_startTime.format(context)}'),
              onTap: _pickTime,
            ),
            Row(
              children: [
                for (final hours in const [2, 4, 6]) ...[
                  if (hours != 2) const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 42,
                      child: SelectableChip(
                        label: '$hours시간',
                        selected: _durationHours == hours,
                        onTap: () => setState(() => _durationHours = hours),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.location_on_outlined),
              title: Text(_location?.displayName ?? '장소 미정'),
              subtitle: const Text('장소를 바꾸려면 누르세요'),
              onTap: _pickPlace,
            ),
            Text(
              '예상 인원 (나 포함)',
              style: AppText.label.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (final count in const [2, 3, 4, 5, 6]) ...[
                  if (count != 2) const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 42,
                      child: SelectableChip(
                        label: count == 6 ? '6명+' : '$count명',
                        selected: _expectedCount == count,
                        onTap: () => setState(() => _expectedCount = count),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            // 2026-11-25 사용 테스트 G7: 모임 만들기와 같은 범위 (순서 규칙만: 응답 마감 < 투표 마감 < 약속, 10분씩)
            // 2026-12-09 번개 모임은 마감 없이 방장이 마친다
            if (_flash) ...[
              const SizedBox(height: 12),
              Text(GroupService.flashNotice(_meetingStart, now: _since) ?? '', style: AppText.caption),
            ],
            if (_collecting && !_flash) ...[
              const SizedBox(height: 12),
              DeadlineSetting(
                title: '응답 마감 시간 설정',
                enabled: _deadlineEnabled,
                value: _deadline,
                latest: GroupService.surveyLatest(_meetingStart, voteOn: _voteDeadlineEnabled, since: _since),
                latestLabel: _near ? '' : surveyLatestLabel(voteOn: _voteDeadlineEnabled),
                onNote: surveyDeadlineOnNote,
                offNote: surveyDeadlineOffNote,
                notice: _deadlineNotice,
                onChanged: (enabled, value) => setState(() {
                  // 켜고 끈 것도 바꾼 것으로 보고 저장할 때 확인한다
                  if (value != _deadline || enabled != _deadlineEnabled) _deadlineTouched = true;
                  _deadlineEnabled = enabled;
                  _deadline = value;
                  _deadlineNotice = null;
                  _error = null;
                  // 2026-11-24 버그 점검 M18·M19: 투표 마감은 응답 마감 뒤여야 한다. 옮기면 알린다 (만들 때와 같은 보정)
                  // G7: 사이는 10분 이상
                  if (enabled && _voteDeadline.isBefore(value.add(GroupService.deadlineGap))) {
                    _voteDeadline = GroupService.defaultVoteDeadline(value, _meetingStart, since: _since);
                    _voteTouched = true;
                    _voteNotice = _voteDeadlineEnabled
                        ? '응답 마감에 맞춰 $_voteName 마감을 ${deadlineWithRo(_voteDeadline)} 옮겼어요'
                        : null;
                  }
                }),
              ),
            ],
            if (!_flash &&
                (widget.session.status == GroupStatus.collecting ||
                    widget.session.status == GroupStatus.voting)) ...[
              const SizedBox(height: 12),
              DeadlineSetting(
                title: '$_voteName 마감 시간 설정',
                enabled: _voteDeadlineEnabled,
                value: _voteDeadline,
                earliest: _collecting && _deadlineEnabled ? _deadline.add(GroupService.deadlineGap) : null,
                earliestLabel: _collecting && _deadlineEnabled ? voteEarliestLabel : '지금',
                latest: GroupService.voteLatest(_meetingStart, since: _since),
                latestLabel: _near ? '' : voteLatestLabel,
                onNote: _voteName == '투표' ? voteDeadlineOnNote : opinionDeadlineOnNote,
                offNote: _voteName == '투표' ? voteDeadlineOffNote : opinionDeadlineOffNote,
                notice: _voteNotice,
                onChanged: (enabled, value) => setState(() {
                  if (value != _voteDeadline || enabled != _voteDeadlineEnabled) _voteTouched = true;
                  _voteDeadlineEnabled = enabled;
                  _voteDeadline = value;
                  _voteNotice = null;
                  _error = null;
                }),
              ),
            ],
            // 저장할 때 찾은 문제는 시트 안에 보인다 (M19: 시트 뒤 SnackBar는 가려졌다)
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: AppText.caption.copyWith(color: AppColors.danger, fontWeight: FontWeight.w600),
                ),
              ),
            const SizedBox(height: 16),
            PrimaryButton(
              label: '저장',
              onPressed: _save,
            ),
          ],
        ),
        ),
      ),
    );
  }
}
