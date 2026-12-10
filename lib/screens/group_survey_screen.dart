import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../data/activity_catalog.dart';
import '../data/dummy_data.dart';
import '../data/food_catalog.dart';
import '../models/group.dart';
import '../models/models.dart';
import '../services/consent_service.dart';
import '../services/course_api_service.dart';
import '../services/group_service.dart';
import '../services/place_conditions.dart';
import '../services/preference_service.dart';
import '../widgets/activity_picker.dart';
import '../widgets/food_picker.dart';
import '../widgets/health_consent_card.dart';
import '../widgets/option_grid.dart';
import '../widgets/place_condition_picker.dart';
import '../widgets/primary_button.dart';
import '../widgets/slot_rank_picker.dart';
import 'consent_screen.dart';
import 'group_lobby_screen.dart';

/// 모임 취향 설문: 한 화면에 (칸 순위 / 먹고 싶은 것 / 못 먹는 것 / 자리 조건 / 하고 싶은 활동 / 중요한 것 / 예산 / 피하고 싶은 것) + 한 줄 메모.
/// 2026-12-09: 맨 위 '이번 코스' 안내 바로 아래에 '중요한 순서대로 눌러 주세요'(칸 순위, [SlotRankPicker]).
/// 2026-12-03 설문 바꾸기 3단계: '원하는 분위기'(하나만) 대신 칸별 자리 조건(칸마다 하나, 방장이 고른 코스 구성의 칸만).
/// 먹고 싶은 것만 필수. 회원이면 '내 취향으로 한 번에' 제출할 수 있다.
/// 화면에 보이는 답이 곧 코스에 쓰는 답이다 (예전에는 우선순위·그 밖에 못 먹는 음식을 저장된 취향에서 몰래 같이 냈는데 쓰지 않았다).
class GroupSurveyScreen extends StatefulWidget {
  final String sessionId;

  /// 초대 코드로 막 참여한 경우: 제출하거나 '나중에'를 누르면 대기실로 간다.
  /// 아니면(대기실에서 연 경우) 닫고 대기실로 돌아간다.
  final bool afterJoin;

  const GroupSurveyScreen({
    super.key,
    required this.sessionId,
    this.afterJoin = false,
  });

  @override
  State<GroupSurveyScreen> createState() => _GroupSurveyScreenState();
}

class _GroupSurveyScreenState extends State<GroupSurveyScreen> {
  final GroupService _groupService = GroupService();
  final PreferenceService _preferenceService = PreferenceService();

  /// 이번 코스의 칸을 중요한 순서대로 (2026-12-09, [SlotRankPicker]). 이번 모임 응답에만 있고 '내 취향'에서 채우지 않는다
  List<String> _slotRanks = [];

  /// 먹고 싶은 음식: 순위대로 갈래(= 알아서)·세부, 그 뒤에 직접 적은 음식 (2026-12-08, [FoodPicker])
  List<String> _food = [];

  /// 칸별 자리 조건 (저장 값: '식사:단체석', '주차'. 고르지 않아도 된다)
  final Set<String> _conditions = {};

  /// 카페 종류 ('동네' / '프랜차이즈', null이면 상관없음). 자리 조건 카페 줄 옆에서 고른다.
  /// 2026-12-08: 방장이 약속 정보에서 고르던 것을 각자 고르고 합친다 (GroupRecommendService.cafeKindFor)
  String? _cafeKind;

  /// 하고 싶은 활동: 대분류(= 알아서)와 하위가 섞인 목록 (2026-12-03 활동 세분화 A안, [ActivityPicker])
  List<String> _activity = [];

  /// 활동 칸에 도착할 것으로 보이는 시각 (모임 날짜·시간·코스 구성으로 짐작). 그때 대부분 닫는 하위 칩을 흐리게 한다.
  /// 모임 정보를 못 불러오면 null (흐리게 하지 않는다)
  DateTime? _activityAt;
  final Set<String> _priority = {};
  final Set<String> _dietary = {};
  final Set<String> _avoid = {};
  String? _budget;
  String _note = '';

  /// 그 밖에 못 먹는 음식 (예: "오이, 가지"). 저장된 내 취향이 있으면 미리 채운다.
  String _dietaryNote = '';

  /// 고른 못 먹는 음식이 '조금도 안 돼요(알레르기)'인지. 기본은 '주메뉴만 피하면 돼요' (2026-12-07)
  bool _dietaryStrict = false;

  /// 중요한 것(우선순위)은 최대 3개 (혼자 설문과 같다)
  static const int _maxPriority = 3;

  /// 마이페이지에 저장된 '내 취향' (회원만)
  UserPreferences? _saved;

  /// 이 모임 (방장이 고른 코스 구성을 보여 주려고). 못 불러오면 null
  GroupSession? _session;

  /// 참여한 사람들 (술집 칸 안내에서 2명 모임인지 보려고, 2026-11-25 사용 테스트 G9). 다시 그려도 한 번만 구독한다.
  late final Stream<List<GroupMember>> _membersStream = _groupService.watchMembers(widget.sessionId);

  bool _loading = true;
  bool _submitting = false;

  /// 건강 정보(못 먹는 음식·알레르기) 동의 (2026-12-08 보안 점검). 동의하지 않았으면 그 질문 대신 안내 카드
  bool _health = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 설문 전에 개인정보 동의를 확인한다 (게스트는 여기서 처음 받는다). 동의하지 않으면 설문을 닫는다.
  Future<bool> _ensureConsent() async {
    ConsentStatus status;
    try {
      status = await ConsentService().load();
    } catch (e) {
      debugPrint('설문: 동의 확인 실패: $e');
      status = ConsentStatus.none;
    }
    if (!status.isCurrent) {
      if (!mounted) return false;
      final guest = FirebaseAuth.instance.currentUser?.isAnonymous ?? true;
      final agreed = await ConsentScreen.open(context, guest: guest, renewal: status.version > 0);
      if (!agreed) return false;
      status = ConsentService().cached ?? status;
    }
    _health = status.health;
    return true;
  }

  /// 이미 응답했으면 그 응답을, 아니면 '내 취향'을 미리 채운다.
  Future<void> _load() async {
    // 첫 화면을 그린 뒤에 동의 화면을 띄울 수 있게 한 박자 쉰다
    await Future<void>.delayed(Duration.zero);
    if (!await _ensureConsent()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('개인정보 수집·이용에 동의해야 설문에 답할 수 있어요.')),
      );
      Navigator.of(context).pop();
      return;
    }
    try {
      final answer = await _groupService.loadMyAnswer(widget.sessionId);
      final saved = await _preferenceService.load();

      final prefill = answer?.preferences ?? saved;
      if (prefill != null) {
        _food = FoodCatalog.normalize(prefill.foodTypes);
        _conditions.addAll(prefill.conditions);
        _cafeKind = prefill.cafeKind;
        _activity = ActivityCatalog.migrate(prefill.activities);
        _priority.addAll(prefill.priorities.take(_maxPriority));
        if (_health) {
          _dietary.addAll(prefill.dietaryRestrictions);
          _dietaryNote = prefill.dietaryNote;
          _dietaryStrict = prefill.dietaryStrict;
        }
        // 화면에 있는 것만 (2026-12-03에 뺀 '걷는 거리가 먼 곳' 등은 읽을 때 이미 옮겨진다)
        _avoid.addAll(prefill.avoidFactors.where(OptionSets.avoidFactors.contains));
        // 예전 선택지에 없는 예산은 비운다
        _budget = OptionSets.budgets.contains(prefill.budget) ? prefill.budget : null;
      }
      _note = answer?.note ?? '';
      _slotRanks = List.of(answer?.slotRanks ?? const <String>[]);
      _saved = saved;
    } catch (e) {
      debugPrint('설문 미리 채우기 실패: $e');
    }
    try {
      // 시간 제한이 있는 읽기 (H11: 끊긴 상태에서 설문 화면이 계속 도는 일 없게)
      _session = await _groupService.loadSession(widget.sessionId);
    } catch (e) {
      debugPrint('설문: 모임 정보 불러오기 실패: $e');
    }
    if (_session case final session?) {
      try {
        _activityAt = CourseApiService().plannedActivityStart(session.toFlowData());
      } catch (e) {
        debugPrint('설문: 활동 시각 짐작 실패: $e');
      }
    }

    if (mounted) setState(() => _loading = false);
  }

  /// 자리 조건을 물을 칸: 방장이 고른 코스 구성 중 식사·카페·술집 (모임 정보를 못 불러오면 식사·카페)
  List<String> get _conditionSlots => PlaceConditionPicker.slotsFor(_session?.courseSlots ?? const []);

  /// 순위를 물을 칸: 위 '이번 코스' 안내와 같은 칸 (방장이 안 골랐으면 기본 구성). 모임 정보를 못 불러오면 묻지 않는다
  List<String> get _rankSlots {
    final session = _session;
    if (session == null) return const [];
    return session.courseSlots.isNotEmpty
        ? session.courseSlots
        : CourseApiService.defaultSlotsFor(session.toFlowData());
  }

  /// 낼 칸 순위 (이번 코스에 있는 칸만)
  List<String> get _tidySlotRanks => SlotRankPicker.tidy(_slotRanks, _rankSlots);

  /// 2026-11-24 버그 점검 M16: 이미 후보를 만들기 시작한 모임이면 응답을 낼 수 없다 (대기실에서 투표는 할 수 있다)
  bool get _closed => _session != null && _session!.status != GroupStatus.collecting;

  void _toggle(Set<String> set, String option) {
    setState(() => set.contains(option) ? set.remove(option) : set.add(option));
  }

  Future<void> _submit(UserPreferences preferences) async {
    if (_submitting) return;
    setState(() => _submitting = true);

    try {
      final step = await _groupService.submitAnswer(
        sessionId: widget.sessionId,
        preferences: preferences,
        note: _note,
        // '내 취향으로 한 번에 응답하기'도 위에서 고른 칸 순위는 같이 낸다
        slotRanks: _tidySlotRanks,
      );
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(submittedMessage(step))),
      );
      _leave();
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('제출하지 못했어요.\n${groupErrorMessage(e)}')),
      );
    }
  }

  void _submitSurvey() {
    // 이번 모임용 응답. 화면에서 고친 그대로 낸다 (우선순위·그 밖에 못 먹는 음식도 AI가 코스를 짤 때 쓴다).
    _submit(UserPreferences(
      foodTypes: List.of(_food),
      // 이번 모임 코스에 없는 칸의 조건은 내지 않는다 (모임 합치기·만족도에 섞이지 않게)
      conditions: PlaceConditions.sanitize(_conditions
          .where((v) => PlaceConditions.slotOf(v) == null || _conditionSlots.contains(PlaceConditions.slotOf(v)))),
      // 카페 칸이 없는 모임이면 내지 않는다 (조건과 같이)
      cafeKind: _conditionSlots.contains('카페') ? _cafeKind : null,
      activities: List.of(_activity),
      budget: _budget,
      // 건강 정보에 동의하지 않았으면 내지 않는다 (2026-12-08 보안 점검, 규칙도 막는다)
      dietaryRestrictions: _health ? _dietary.toList() : const [],
      priorities: _priority.toList(),
      avoidFactors: _avoid.toList(),
      dietaryNote: _health ? _dietaryNote.trim() : '',
      // 고른 못 먹는 음식이 있을 때만 (2026-12-07)
      dietaryStrict: _health && _dietaryStrict && _dietary.isNotEmpty,
    ));
  }

  void _togglePriority(String option) {
    if (_priority.contains(option)) {
      setState(() => _priority.remove(option));
    } else if (_priority.length < _maxPriority) {
      setState(() => _priority.add(option));
    } else {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          content: Text('중요한 것은 최대 3개까지 고를 수 있어요'),
          duration: Duration(seconds: 1),
        ));
    }
  }

  void _leave() {
    if (widget.afterJoin) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => GroupLobbyScreen(sessionId: widget.sessionId),
        ),
      );
    } else {
      Navigator.of(context).pop();
    }
  }

  Widget _section(String title, String hint) {
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(title, style: AppText.headline),
          const SizedBox(width: 6),
          Text(hint, style: AppText.small),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final saved = _saved;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.afterJoin,
        leading: widget.afterJoin
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back_ios_new, size: 18),
                onPressed: () => Navigator.of(context).pop(),
              ),
        title: const Text('내 취향 알려주기'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                children: [
                  const Text(
                    '30초면 끝나요!',
                    style: AppText.title1,
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    '모두의 취향을 모아 다 같이 만족할 코스를 찾아드려요',
                    style: AppText.label,
                  ),
                  if (_session case final session?)
                    _CoursePlanNote(session: session, members: session.hasBar ? _membersStream : null),
                  // 2026-12-09 사용자 요청: 이번 코스의 칸을 중요한 순서대로 (A안, 문구 1번). 안 고르면 칸마다 같은 무게
                  if (SlotRankPicker.asks(_rankSlots)) ...[
                    _section('중요한 순서대로 눌러 주세요', '선택'),
                    SlotRankPicker(
                      slots: _rankSlots,
                      ranks: _tidySlotRanks,
                      onChanged: (ranks) => setState(() => _slotRanks = ranks),
                    ),
                  ],
                  if (_closed)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(top: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.dangerSoft,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                      child: Text(
                        '이미 코스를 만들기 시작해서 응답을 낼 수 없어요. 대기실에서 코스에 의견을 내 주세요.',
                        style: AppText.caption.copyWith(color: AppColors.danger),
                      ),
                    ),
                  if (saved != null) ...[
                    const SizedBox(height: 16),
                    InkWell(
                      onTap: _submitting || _closed ? null : () => _submit(saved),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceSubtle,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.divider),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.bolt, color: AppColors.primary),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    '내 취향으로 한 번에 응답하기',
                                    style: AppText.bodyStrong,
                                  ),
                                  for (final line in saved.summaryLines)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        line,
                                        style: AppText.label,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right, color: AppColors.textTertiary),
                          ],
                        ),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 14),
                      child: Text(
                        '또는 이번 모임에 맞게 골라 주세요',
                        style: AppText.label,
                      ),
                    ),
                  ],
                  // 2026-12-08: 누른 순서가 1·2·3순위, 고른 음식 아래에 세부 종류 (칩 아래 칸에 직접 적을 수도 있다)
                  _section('먹고 싶은 음식', '1~3순위'),
                  FoodPicker(
                    selected: _food,
                    onChanged: (values) => setState(() => _food = values),
                  ),
                  // 2026-12-03 설문 바꾸기 회의: 못 먹는 음식·알레르기는 먹고 싶은 음식 바로 아래 (혼자 설문과 같이)
                  _section('못 먹는 음식 · 알레르기', '선택'),
                  if (!_health) HealthConsentCard(onAgreed: () => setState(() => _health = true)),
                  if (_health) ...[
                    OptionChips(
                      options: OptionSets.dietaryRestrictions,
                      selected: _dietary,
                      onToggle: (o) => _toggle(_dietary, o),
                    ),
                    // 고른 음식이 있으면 얼마나 피할지 하나 (2026-12-07, 혼자 설문과 같다)
                    if (_dietary.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      const Text('얼마나 피해야 하나요?', style: AppText.label),
                      const SizedBox(height: 8),
                      OptionChips(
                        options: OptionSets.dietaryLevels,
                        selected: {
                          _dietaryStrict ? OptionSets.dietaryStrictLevel : OptionSets.dietaryMainOnlyLevel,
                        },
                        onToggle: (o) => setState(() => _dietaryStrict = o == OptionSets.dietaryStrictLevel),
                      ),
                    ],
                    const SizedBox(height: 10),
                    CustomNoteField(
                      hintText: '그 밖에 못 먹는 음식이 있나요?\n예: 오이, 가지',
                      initialValue: _dietaryNote,
                      onChanged: (value) => _dietaryNote = value,
                    ),
                  ],
                  if (_conditionSlots.isNotEmpty) ...[
                    _section('자리 조건', '선택 · 칸마다 하나'),
                    const Padding(
                      padding: EdgeInsets.only(bottom: 10),
                      child: Text('카카오맵 정보와 후기로 맞는 곳을 먼저 찾아요', style: AppText.caption),
                    ),
                    PlaceConditionPicker(
                      slots: _conditionSlots,
                      selected: _conditions,
                      onChanged: () => setState(() {}),
                      cafeKind: _cafeKind,
                      onCafeKindChanged: (kind) => setState(() => _cafeKind = kind),
                    ),
                  ],
                  _section('하고 싶은 활동', '선택'),
                  // 2026-12-03 활동 세분화 A안: 대분류를 누르면 그 자리에서 하위가 펼쳐진다 (안 고르면 '알아서')
                  ActivityPicker(
                    selected: _activity,
                    band: _activityAt == null ? null : ActivityCatalog.bandAt(_activityAt!),
                    timeLabel: _activityAt == null ? null : ActivityPicker.timeLabelOf(_activityAt!),
                    onChanged: (values) => setState(() => _activity = values),
                  ),
                  _section('중요한 것', '선택 · 최대 3개'),
                  // 친구 쪽에서 설문 선택지를 모두 알약 칩(OptionChips)으로 바꿔서 같은 모양으로
                  OptionChips(
                    options: OptionSets.priorities,
                    selected: _priority,
                    onToggle: _togglePriority,
                  ),
                  _section('1인 예산', '선택'),
                  OptionChips(
                    options: OptionSets.budgets,
                    selected: _budget == null ? {} : {_budget!},
                    onToggle: (o) => setState(() => _budget = _budget == o ? null : o),
                  ),
                  _section('피하고 싶은 것', '선택'),
                  OptionChips(
                    options: OptionSets.avoidFactors,
                    selected: _avoid,
                    onToggle: (o) => _toggle(_avoid, o),
                  ),
                  _section('한 줄 메모', '선택'),
                  CustomNoteField(
                    hintText: '예: 오늘은 많이 걷기 싫어요, 고기 먹고 싶어요',
                    maxLength: 40,
                    initialValue: _note,
                    onChanged: (value) => _note = value,
                  ),
                ],
              ),
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PrimaryButton(
                label: _submitting ? '제출하는 중...' : '응답 제출하기',
                onPressed: _food.isEmpty || _submitting || _loading || _closed ? null : _submitSurvey,
              ),
              if (widget.afterJoin)
                TextButton(
                  onPressed: _submitting ? null : _leave,
                  child: Text(_closed ? '대기실로 가기' : '나중에 할게요'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 응답을 낸 뒤 안내 (2026-11-25 사용 테스트 G11).
/// 이 응답으로 모두 응답했거나 마감이 지나 후보 만들기가 바로 시작되면 그렇게 알린다.
/// (전에는 마지막 사람이 내서 후보를 만들기 시작했는데도 "모두 응답하면 보여드릴게요"라고 했다)
String submittedMessage(SurveyStep step) => switch (step) {
      SurveyStep.everyoneResponded => '모두 응답했어요. 코스를 만들고 있어요.',
      SurveyStep.deadlinePassed || SurveyStep.forcedEnd => '응답 마감이 지나서 지금까지 응답한 사람 기준으로 코스를 만들고 있어요.',
      SurveyStep.waiting || SurveyStep.cancel => '응답 완료! 모두 응답하면 코스를 보여드릴게요.',
    };

/// 술자리 안내 (2차 술집이 있을 때). 2명 모임이면 누가 골랐는지 알 수 있다고 덧붙인다 (2026-11-25 사용 테스트 G9)
String barNoteText({required bool twoPeople}) => "2차로 술집에도 가요. 술자리가 싫으면 아래 '피하고 싶은 것'에서 '술자리'를 골라 주세요. "
    '한 명이라도 고르면 술집 대신 다른 곳으로 짜고, 누가 골랐는지는 알리지 않아요.'
    '${twoPeople ? ' 다만 2명 모임이라 누가 골랐는지 알 수 있어요.' : ''}';

/// 설문 위: 방장이 고른 코스 구성. 2차 술집이 있으면 술자리가 싫은 사람이 '술자리'를 고르면 된다고 알려 준다.
/// (한 명이라도 고르면 술집 대신 다른 곳으로 짜고, 누가 골랐는지는 알리지 않는다. GroupRecommendService.replaceBarSlot)
/// 2026-11-25 사용 테스트 G9: 2명 모임(예상 인원 2명이거나 참여한 사람이 2명)은 익명이 아니라서 그렇다고 알린다.
/// 참여 인원은 설문을 채우는 사이에도 바뀔 수 있어서 실시간으로 받는다.
class _CoursePlanNote extends StatelessWidget {
  final GroupSession session;

  /// 지금 참여한 사람들 (술집이 있을 때만 받는다. 모르면 null)
  final Stream<List<GroupMember>>? members;

  const _CoursePlanNote({required this.session, this.members});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: session.hasBar ? AppColors.primarySoft : AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '이번 코스: ${GroupService.courseLabelFor(session)}',
            style: AppText.bodyStrong,
          ),
          if (session.hasBar) ...[
            const SizedBox(height: 4),
            StreamBuilder<List<GroupMember>>(
              stream: members,
              builder: (context, snapshot) => Text(
                barNoteText(
                  twoPeople: GroupService.isTwoPersonGroup(session, memberCount: snapshot.data?.length),
                ),
                style: AppText.caption.copyWith(color: AppColors.primaryDark),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
