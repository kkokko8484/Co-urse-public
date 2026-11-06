import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../data/dummy_data.dart';
import '../models/group.dart';
import '../models/models.dart';
import '../services/course_title.dart';
import '../services/group_service.dart';
import '../widgets/option_grid.dart';
import '../widgets/deadline_setting.dart';
import '../widgets/primary_button.dart';
import '../widgets/selectable_chip.dart';
import '../widgets/step_scaffold.dart';
import 'group_lobby_screen.dart';

/// 친구들과 함께: 날짜·장소 다음 마지막 단계. 상황만 고르면 방이 만들어진다.
/// 모임 이름·설문 마감은 자동으로 정하고, 닉네임은 회원이면 자동으로 쓴다.
class GroupCreateScreen extends StatefulWidget {
  final CourseFlowData data;
  final int stepIndex;
  final int stepTotal;

  const GroupCreateScreen({
    super.key,
    required this.data,
    required this.stepIndex,
    required this.stepTotal,
  });

  @override
  State<GroupCreateScreen> createState() => _GroupCreateScreenState();
}

class _GroupCreateScreenState extends State<GroupCreateScreen> {
  final GroupService _groupService = GroupService();
  final TextEditingController _nicknameController = TextEditingController();

  String? _situation;

  /// 예상 인원 (나 포함). 이만큼 모여 응답해야 자동으로 후보를 만든다.
  int? _expectedCount;

  /// 응답 마감 (카톡 투표처럼 방장이 켜고 날짜·시간을 고른다). 기본값은 켜짐 + 자동 추천 시각
  bool _deadlineEnabled = true;
  late DateTime _deadline = GroupService.surveyDeadline(_meetingStart);

  /// 투표 마감 (기본: 응답 마감 1시간 뒤, 강제 마감(약속 30분 전)은 넘지 않게)
  bool _voteDeadlineEnabled = true;
  late DateTime _voteDeadline = _defaultVoteDeadline(_deadline);

  DateTime _defaultVoteDeadline(DateTime surveyDeadline) {
    final wanted = surveyDeadline.add(const Duration(hours: 1));
    final cutoff = voteCutoffFor(_meetingStart);
    return wanted.isAfter(cutoff) ? cutoff : wanted;
  }
  /// 장소 사이 최대 도보 시간 (기본 20분)
  int _maxWalkMinutes = 20;
  static const List<int> _walkOptions = [10, 15, 20];

  static const List<(String, int)> _countOptions = [
    ('2명', 2),
    ('3명', 3),
    ('4명', 4),
    ('5명', 5),
    ('6명+', 6),
  ];

  /// 회원 닉네임을 못 찾으면(게스트) 닉네임 입력칸을 보여준다.
  bool _needsNickname = false;
  bool _loadingNickname = true;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    _situation = widget.data.situation;
    _loadNickname();
  }

  Future<void> _loadNickname() async {
    String? nickname;
    try {
      nickname = await _groupService.savedNickname();
    } catch (e) {
      debugPrint('닉네임 불러오기 실패: $e');
    }
    if (!mounted) return;

    setState(() {
      _nicknameController.text = nickname ?? '';
      _needsNickname = nickname == null || nickname.trim().isEmpty;
      _loadingNickname = false;
    });
  }

  @override
  void dispose() {
    _nicknameController.dispose();
    super.dispose();
  }

  DateTime get _meetingStart {
    final date = widget.data.date ?? DateTime.now();
    final time = widget.data.startTime;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  /// 예: "10/31 홍대 생일 모임", "11/19 배화여대 가벼운 모임"
  String get _autoTitle {
    final date = widget.data.date ?? DateTime.now();
    final place = widget.data.meetingLocation;
    final where = place == null ? '' : ' ${CourseTitle.shortPlace(place.displayName)}';
    final situation = _situation == null || _situation == '기타' ? '' : ' $_situation';
    // '가벼운 모임'처럼 이미 '모임'으로 끝나면 또 붙이지 않는다. ("가벼운 모임 모임" 방지)
    if (situation.endsWith('모임')) return '${date.month}/${date.day}$where$situation';
    return '${date.month}/${date.day}$where$situation 모임';
  }

  bool get _canCreate =>
      _situation != null &&
      _expectedCount != null &&
      !_loadingNickname &&
      _nicknameController.text.trim().isNotEmpty &&
      !_creating;

  Future<void> _create() async {
    FocusScope.of(context).unfocus();
    setState(() => _creating = true);

    widget.data.situation = _situation;

    try {
      final sessionId = await _groupService.createSession(
        data: widget.data,
        title: _autoTitle,
        hostNickname: _nicknameController.text,
        expectedCount: _expectedCount!,
        maxWalkMinutes: _maxWalkMinutes,
        deadline: _deadlineEnabled ? _deadline : null,
        voteDeadline: _voteDeadlineEnabled ? _voteDeadline : null,
      );

      if (!mounted) return;

      // 만들기 흐름(날짜·장소·설정)을 닫고 홈 위에 대기실을 연다.
      final navigator = Navigator.of(context);
      navigator.popUntil((route) => route.isFirst);
      navigator.push(
        MaterialPageRoute(
          builder: (_) => GroupLobbyScreen(sessionId: sessionId),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _creating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('모임을 만들지 못했어요.\n${groupErrorMessage(e)}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return StepScaffold(
      title: '약속 정보',
      stepIndex: widget.stepIndex,
      stepTotal: widget.stepTotal,
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),
            const Text(
              '어떤 모임인가요?',
              style: AppText.title1,
            ),
            const SizedBox(height: 6),
            const Text(
              '방을 만들고 친구들을 초대하면\n각자 취향을 모아 코스를 추천해 드려요!',
              style: AppText.label,
            ),
            const SizedBox(height: 16),
            OptionGrid(
              options: OptionSets.situations,
              selected: _situation == null ? {} : {_situation!},
              onToggle: (o) => setState(() {
                _situation = _situation == o ? null : o;
              }),
            ),
            const SizedBox(height: 24),
            const Text('몇 명이 만나요? (나 포함)', style: AppText.headline),
            const SizedBox(height: 4),
            Text(
              '이만큼 모여서 응답하면 바로 코스를 추천해 드려요',
              style: AppText.small.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                for (var i = 0; i < _countOptions.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 42,
                      child: SelectableChip(
                        label: _countOptions[i].$1,
                        selected: _expectedCount == _countOptions[i].$2,
                        onTap: () => setState(
                          () => _expectedCount = _countOptions[i].$2,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 24),
            const Text('장소 사이 걷는 시간', style: AppText.headline),
            const SizedBox(height: 4),
            Text(
              '후보 코스의 장소끼리 이 시간 안에서 골라요',
              style: AppText.small.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                for (var i = 0; i < _walkOptions.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 42,
                      child: SelectableChip(
                        label: '${_walkOptions[i]}분 이내',
                        selected: _maxWalkMinutes == _walkOptions[i],
                        onTap: () => setState(() => _maxWalkMinutes = _walkOptions[i]),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (_needsNickname) ...[
              const SizedBox(height: 24),
              const Text('내 닉네임', style: AppText.headline),
              const SizedBox(height: 8),
              TextField(
                controller: _nicknameController,
                maxLength: 10,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: '친구들에게 보일 이름',
                  counterText: '',
                ),
              ),
            ],
            const SizedBox(height: 20),
            DeadlineSetting(
              title: '응답 마감 시간 설정',
              enabled: _deadlineEnabled,
              value: _deadline,
              latest: surveyCutoffFor(_meetingStart),
              latestLabel: surveyCutoffLabel,
              onNote: surveyDeadlineOnNote,
              offNote: surveyDeadlineOffNote,
              onChanged: (enabled, value) => setState(() {
                _deadlineEnabled = enabled;
                _deadline = value;
                // 투표 마감은 설문 마감 이후여야 한다.
                if (enabled && !_voteDeadline.isAfter(value)) {
                  _voteDeadline = _defaultVoteDeadline(value);
                }
              }),
            ),
            const SizedBox(height: 16),
            DeadlineSetting(
              title: '투표 마감 시간 설정',
              enabled: _voteDeadlineEnabled,
              value: _voteDeadline,
              earliest: _deadlineEnabled ? _deadline : null,
              earliestLabel: _deadlineEnabled ? '응답 마감' : '지금',
              latest: voteCutoffFor(_meetingStart),
              latestLabel: voteCutoffLabel,
              onNote: voteDeadlineOnNote,
              offNote: voteDeadlineOffNote,
              onChanged: (enabled, value) => setState(() {
                _voteDeadlineEnabled = enabled;
                _voteDeadline = value;
              }),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
      bottomButton: PrimaryButton(
        label: _creating ? '만드는 중...' : '모임 만들기',
        onPressed: _canCreate ? _create : null,
      ),
    );
  }
}
