import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../data/dummy_data.dart';
import '../models/group.dart' show deadlineAnchorFor, isFlashMeeting;
import '../models/models.dart';
import '../models/transport.dart';
import '../services/course_title.dart';
import '../services/group_service.dart';
import '../widgets/option_grid.dart';
import '../widgets/deadline_setting.dart';
import '../widgets/primary_button.dart';
import '../widgets/selectable_chip.dart';
import '../widgets/situation_description.dart';
import '../widgets/soft_notice.dart';
import '../widgets/step_scaffold.dart';
import 'group_lobby_screen.dart';
import '../utils/kst.dart';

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

  /// '기타' 상황을 고르고 적은 말 (예: "동호회 정모"). AI가 코스를 짤 때 '기타' 대신 이 말을 본다.
  late String _situationNote = widget.data.situationNote;

  /// 예상 인원 (나 포함). 이만큼 모여 응답해야 자동으로 후보를 만든다.
  int? _expectedCount;

  /// 응답·투표 마감 기본값 (2026-11-25 사용 테스트 G7: 약속 당일로 몰리지 않게 약속까지 남은 시간에 맞춰 넉넉하게.
  /// 대기실 '약속 정보 수정'과 같은 GroupService.defaultDeadlines)
  late final ({DateTime survey, DateTime vote}) _initialDeadlines = GroupService.defaultDeadlines(_meetingStart);

  /// 응답 마감 (카톡 투표처럼 방장이 켜고 날짜·시간을 고른다). 기본값은 켜짐 + 자동 추천 시각
  /// 3일 넘게 남음 지금+24시간 / 1~3일 지금+12시간 / 하루 안 남은 시간의 1/3 (최소 20분)
  bool _deadlineEnabled = true;
  late DateTime _deadline = _initialDeadlines.survey;

  /// 투표 마감 (기본: 응답 마감과 약속 사이의 대략 중간, 투표 시간 30분~24시간, 약속 10분 전까지)
  /// 방장이 고를 때 막는 건 순서뿐: 응답 마감 10분 뒤 ~ 약속 10분 전 (GroupService.deadlineProblem)
  bool _voteDeadlineEnabled = true;
  late DateTime _voteDeadline = _initialDeadlines.vote;

  /// 방장이 마감 시각을 직접 골랐는지. 안 골랐으면 만들 때 기본값을 다시 계산한다 (2026-11-24 버그 점검 M17)
  bool _deadlineTouched = false;
  bool _voteTouched = false;

  /// 응답 마감 때문에 투표 마감을 옮겼을 때 알리는 말 (M18)
  String? _voteNotice;

  /// 만들 때 확인한 마감 문제 (M17·M19, 마감 칸 아래에 보인다)
  String? _surveyError;
  String? _voteError;

  DateTime _defaultVoteDeadline(DateTime surveyDeadline) =>
      GroupService.defaultVoteDeadline(surveyDeadline, _meetingStart, since: Kst.now());

  // 장소 사이 걷는 시간·이동 방법은 앞 단계(만나는 곳)에서 고른다 (2026-12-05 이동 시안: 여기 있던 걷는 시간 칩은 뺐다)

  /// 차 한 대에 타는 사람 (운전자 포함 5명). 이보다 많으면 자차 대신 택시를 권한다.
  static const int carSeats = 5;

  /// 자차인데 예상 인원이 차 한 대보다 많은지
  bool get _tooManyForCar =>
      widget.data.transportMode == TransportMode.car && (_expectedCount ?? 0) > carSeats;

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
    final date = widget.data.date ?? Kst.now();
    final time = widget.data.startTime;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  /// 약속까지 30분이 안 남은 번개 모임인지 (2026-12-09: 마감 칸 없이 모두 응답하거나 방장이 마친다)
  bool get _flash => isFlashMeeting(_meetingStart, since: Kst.now());

  /// 약속까지 40분이 안 남아 40분 남은 약속처럼 마감을 재는지 (마감 칸의 '약속 n분 전' 이름표가 맞지 않는다)
  bool get _near => deadlineAnchorFor(_meetingStart, since: Kst.now()) != _meetingStart;

  /// 상황 → 모임 이름에 넣는 말 (2026-12-03 상황 목록을 바꿈). 평소처럼 편하게·기타는 넣지 않는다.
  static const _titleWords = {
    '축하할 날': '축하',
    '오랜만의 만남': '반가운',
    '신나게 놀기': '신나는',
    '여유롭게 쉬기': '힐링',
  };

  /// 예: "10/31 홍대 축하 모임", "11/19 배화여대 모임"
  String get _autoTitle {
    final date = widget.data.date ?? Kst.now();
    final place = widget.data.meetingLocation;
    final where = place == null ? '' : ' ${CourseTitle.shortPlace(place.displayName)}';
    final word = _titleWords[_situation];
    final situation = word == null ? '' : ' $word';
    return '${date.month}/${date.day}$where$situation 모임';
  }

  bool get _canCreate =>
      _situation != null &&
      _expectedCount != null &&
      !_loadingNickname &&
      _nicknameController.text.trim().isNotEmpty &&
      GroupService.meetingStartProblem(_meetingStart) == null &&
      !_creating;

  void _show(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// 2026-11-24 버그 점검 M17: 만들기를 누른 때 마감을 다시 확인한다.
  /// 직접 고르지 않은 마감은 지금 기준 기본값으로 다시 계산하고, 직접 고른 마감이 지났으면 막는다.
  bool _checkDeadlines() {
    final now = Kst.now();
    final meetingProblem = GroupService.meetingStartProblem(_meetingStart, now: now);
    if (meetingProblem != null) {
      _show(meetingProblem);
      return false;
    }
    // 번개 모임은 마감이 없다 (2026-12-09)
    if (_flash) return true;
    setState(() {
      // 투표 마감을 껐으면 응답 마감은 약속 40분 전까지라 그에 맞춘 기본값 (G7)
      if (!_deadlineTouched) {
        _deadline = GroupService.surveyDeadline(_meetingStart, now: now, voteOn: _voteDeadlineEnabled);
      }
      if (!_voteTouched) {
        final vote = _defaultVoteDeadline(_deadline);
        if (vote != _voteDeadline) _voteNotice = null;
        _voteDeadline = vote;
      }
      final survey = _deadlineEnabled ? _deadline : null;
      _surveyError = GroupService.deadlineProblem(
        meetingStart: _meetingStart,
        survey: survey,
        voteOn: _voteDeadlineEnabled,
        now: now,
      );
      _voteError = _surveyError != null
          ? null
          : GroupService.deadlineProblem(
              meetingStart: _meetingStart,
              survey: survey,
              vote: _voteDeadlineEnabled ? _voteDeadline : null,
              voteOn: _voteDeadlineEnabled,
              now: now,
            );
    });
    final problem = _surveyError ?? _voteError;
    if (problem != null) _show(problem);
    return problem == null;
  }

  Future<void> _create() async {
    FocusScope.of(context).unfocus();
    if (!_checkDeadlines()) return;
    setState(() => _creating = true);

    widget.data
      ..situation = _situation
      ..situationNote = _situation == '기타' ? _situationNote.trim() : '';

    try {
      final sessionId = await _groupService.createSession(
        data: widget.data,
        title: _autoTitle,
        hostNickname: _nicknameController.text,
        expectedCount: _expectedCount!,
        deadline: _deadlineEnabled && !_flash ? _deadline : null,
        voteDeadline: _voteDeadlineEnabled && !_flash ? _voteDeadline : null,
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

  // 2026-11-25 사용 테스트 G7: 고를 수 있는 범위는 순서 규칙만 (응답 마감 < 투표 마감 < 약속, 10분씩).
  // '약속 1시간 30분 전·30분 전'은 마감을 껐을 때의 안전장치라 끝으로 막지 않는다.
  // 2026-12-08 가독성 B안: 두 칸은 [바꾸기]로 여는 창 안에 있다. [update]는 화면(요약 상자)과 창을 함께 다시 그린다.

  /// 응답 마감 칸
  Widget _surveySetting(void Function(VoidCallback) update) => DeadlineSetting(
        title: '응답 마감 시간 설정',
        enabled: _deadlineEnabled,
        value: _deadline,
        latest: GroupService.surveyLatest(_meetingStart, voteOn: _voteDeadlineEnabled, since: Kst.now()),
        latestLabel: _near ? '' : surveyLatestLabel(voteOn: _voteDeadlineEnabled),
        onNote: surveyDeadlineOnNote,
        offNote: surveyDeadlineOffNote,
        error: _surveyError,
        onChanged: (enabled, value) => update(() {
          if (value != _deadline) _deadlineTouched = true;
          _deadlineEnabled = enabled;
          _deadline = value;
          _surveyError = null;
          _voteError = null;
          // 투표 마감은 응답 마감보다 10분 이상 뒤여야 한다. 옮기면 알린다 (M18: 전에는 말없이 바뀌었다)
          if (enabled && _voteDeadline.isBefore(value.add(GroupService.deadlineGap))) {
            _voteDeadline = _defaultVoteDeadline(value);
            _voteNotice = _voteDeadlineEnabled
                ? '응답 마감에 맞춰 의견 마감을 ${deadlineWithRo(_voteDeadline)} 옮겼어요'
                : null;
          }
        }),
      );

  /// 의견 마감 칸
  Widget _voteSetting(void Function(VoidCallback) update) => DeadlineSetting(
        title: '의견 마감 시간 설정',
        enabled: _voteDeadlineEnabled,
        value: _voteDeadline,
        earliest: _deadlineEnabled ? _deadline.add(GroupService.deadlineGap) : null,
        earliestLabel: _deadlineEnabled ? voteEarliestLabel : '지금',
        latest: GroupService.voteLatest(_meetingStart, since: Kst.now()),
        latestLabel: _near ? '' : voteLatestLabel,
        onNote: opinionDeadlineOnNote,
        offNote: opinionDeadlineOffNote,
        notice: _voteNotice,
        error: _voteError,
        onChanged: (enabled, value) => update(() {
          if (value != _voteDeadline) _voteTouched = true;
          _voteDeadlineEnabled = enabled;
          _voteDeadline = value;
          _voteNotice = null;
          _voteError = null;
          // 투표 마감을 켜고 끄면 응답 마감의 끝(약속 20분 전 / 40분 전)이 바뀌어서 지난 안내는 지운다
          _surveyError = null;
        }),
      );

  /// [바꾸기]: 응답·의견 마감 칸이 든 창 (2026-12-08 가독성 B안). 바꾼 것은 바로 요약 상자에도 보인다.
  Future<void> _openDeadlines() {
    FocusScope.of(context).unfocus();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheet) {
          void update(VoidCallback change) {
            setState(change);
            setSheet(() {});
          }

          // 위쪽 손잡이는 앱 테마(bottomSheetTheme.showDragHandle)가 그린다.
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(sheetContext).viewInsets.bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('마감 시간', style: AppText.title3),
                const SizedBox(height: 4),
                _surveySetting(update),
                const SizedBox(height: 16),
                _voteSetting(update),
                const SizedBox(height: 20),
                PrimaryButton(label: '완료', onPressed: () => Navigator.of(sheetContext).pop()),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 요약 상자 아래 회색 한 줄: 방장이 손대지 않은 기본 마감일 때만
  String? get _deadlineNote => !_deadlineTouched && !_voteTouched && _deadlineEnabled && _voteDeadlineEnabled
      ? (_near ? '약속이 가까워 짧게 정해 뒀어요' : '약속 시간에 맞춰 정해 뒀어요')
      : null;

  @override
  Widget build(BuildContext context) {
    // 2026-12-09: 손대지 않은 기본 마감은 다시 그릴 때마다 지금 기준으로 (화면을 오래 열어 두면 지난 마감이 보였다.
    // 번개 모임은 몇 분 차이로 마감이 크게 달라진다). 지난 약속이면 그대로 둔다 (위 빨간 안내가 먼저).
    if (GroupService.meetingStartProblem(_meetingStart) == null) {
      if (!_deadlineTouched) {
        _deadline = GroupService.surveyDeadline(_meetingStart, voteOn: _voteDeadlineEnabled);
      }
      if (!_voteTouched) _voteDeadline = _defaultVoteDeadline(_deadline);
    }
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
            // 2026-12-08 가독성 B안: 두 줄 설명을 한 줄로
            const Text('친구들 취향을 모아 코스를 짜 드려요', style: AppText.label),
            const SizedBox(height: 16),
            OptionChips(
              options: OptionSets.situations,
              selected: _situation == null ? {} : {_situation!},
              onToggle: (o) => setState(() {
                _situation = _situation == o ? null : o;
              }),
            ),
            // 고른 칩 아래에 그 상황의 뜻 (혼자 코스의 상황 화면과 같은 말, S12). 여기서는 주황 상자 없이 회색 한 줄 (2026-12-08)
            SituationDescription(situation: _situation, plain: true),
            // '기타'를 고르면 어떤 모임인지 적는다 (AI가 코스를 짤 때 '기타' 대신 이 말을 본다)
            if (_situation == '기타') ...[
              const SizedBox(height: 12),
              CustomNoteField(
                hintText: '어떤 모임인가요?\n예: 동호회 정모, 부모님 생신',
                initialValue: _situationNote,
                onChanged: (value) => _situationNote = value,
              ),
            ],
            const SizedBox(height: 24),
            // 이만큼 모여 응답하면 바로 코스를 만든다는 말은 대기실 안내 띠에 있다 (2026-12-08 가독성 B안)
            const Text('몇 명이 만나요? (나 포함)', style: AppText.headline),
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
            // 만나는 곳에서 자차를 골랐는데 6명 이상이면: 차 한 대로는 부족하다 (12/03 이동 시안)
            if (_tooManyForCar) ...[
              const SizedBox(height: 10),
              SoftNotice(
                title: '${_expectedCount!}명이면 차 한 대로는 부족해요',
                body: '만나는 곳에서 자차를 골랐어요. 차를 두 대 가져오거나 택시로 바꿔 주세요. 택시는 1인 요금으로 보여 드려요.',
                actionLabel: '택시로 바꾸기',
                onAction: () {
                  setState(() => widget.data.transportMode = TransportMode.taxi);
                  _show('이동 방법을 택시로 바꿨어요');
                },
              ),
            ],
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
            // 2026-11-24 버그 점검 H6: 약속이 너무 가까우면 만들자마자 취소되지 않게 미리 막고 안내한다.
            if (GroupService.meetingStartProblem(_meetingStart) case final problem?) ...[
              const SizedBox(height: 20),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.dangerSoft,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Text(problem, style: AppText.caption.copyWith(color: AppColors.danger)),
              ),
            ] else if (GroupService.flashNotice(_meetingStart) case final notice?) ...[
              const SizedBox(height: 20),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Text(notice, style: AppText.caption.copyWith(color: AppColors.primaryDark)),
              ),
            ],
            // 2026-12-09 번개 모임은 마감이 없어서 마감 칸을 감춘다 (위 안내 상자에 진행 방법)
            if (!_flash) ...[
              const SizedBox(height: 24),
              // 2026-12-08 가독성 B안: 마감 칸 두 개는 요약 상자로 접고 [바꾸기]로 연 창에서 고친다 (기본값 그대로 둘 때가 많다)
              const Text('마감 시간', style: AppText.headline),
              const SizedBox(height: 10),
              DeadlineSummary(
                rows: [
                  ('응답 마감', _deadlineEnabled ? _deadline : null),
                  ('의견 마감', _voteDeadlineEnabled ? _voteDeadline : null),
                ],
                // 만들 때 찾은 문제는 창을 열지 않아도 보이게 (창 안 마감 칸에도 같은 글자)
                error: (_deadlineEnabled ? _surveyError : null) ?? (_voteDeadlineEnabled ? _voteError : null),
                note: _deadlineNote,
                onTap: _openDeadlines,
              ),
            ],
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
