import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../data/activity_catalog.dart';
import '../data/dummy_data.dart';
import '../data/survey_values.dart';
import '../models/models.dart';
import '../services/consent_service.dart';
import '../services/course_api_service.dart';
import '../services/place_conditions.dart';
import '../widgets/activity_picker.dart';
import '../widgets/food_picker.dart';
import '../widgets/health_consent_card.dart';
import '../widgets/option_grid.dart';
import '../widgets/place_condition_picker.dart';
import '../widgets/primary_button.dart';
import '../widgets/step_scaffold.dart';
import 'avoid_screen.dart';

/// 두 흐름 공통 단계: 어떤 취향을 선호하시나요?
/// (음식 취향 / 못 먹는 음식·알레르기 / 자리 조건 / 하고 싶은 활동 / 우선순위 / 예산 범위)
/// 2026-12-03 설문 바꾸기 회의: 못 먹는 음식·알레르기를 피할 요소 화면에서 음식 취향 바로 아래로 옮겼다.
/// 같은 날 3단계: 모든 칸 공통 '분위기'(하나만, 필수) 대신 칸별 자리 조건(칸마다 하나, 선택)을 묻는다.
class PreferenceScreen extends StatefulWidget {
  final CourseFlowData data;
  final int stepIndex;
  final int stepTotal;

  /// 마이페이지 '내 취향' 편집 모드. 피할 요소까지 저장하면 이 화면도 true로 닫힌다.
  final bool editingProfile;

  /// 가입 마무리의 취향 단계 (sign_up_flow.dart). [editingProfile]과 같이 쓰고, 제목·안내만 가입에 맞춘다.
  final bool signUp;

  /// 예전 설문으로 고른 취향이 있는 계정이 새 설문으로 다시 고르는 단계 (sign_up_flow.dart, 2026-12-03).
  /// [editingProfile]과 같이 쓰고, 제목·안내만 다르다. 전에 고른 답은 [data]에 채워서 연다.
  final bool retake;

  const PreferenceScreen({
    super.key,
    required this.data,
    required this.stepIndex,
    required this.stepTotal,
    this.editingProfile = false,
    this.signUp = false,
    this.retake = false,
  });

  @override
  State<PreferenceScreen> createState() => _PreferenceScreenState();
}

class _PreferenceScreenState extends State<PreferenceScreen> {
  /// 먹고 싶은 음식: 순위대로 갈래(= 알아서)·세부, 그 뒤에 직접 적은 음식 (2026-12-08, [FoodPicker])
  List<String> _food = [];
  final Set<String> _priority = {};

  /// 하고 싶은 활동: 대분류(= 알아서)와 하위가 섞인 목록. 예전 칩('산책', '게임·오락')은 새 이름으로 옮긴다.
  /// (2026-12-03 활동 세분화 A안, [ActivityPicker])
  late List<String> _activity = ActivityCatalog.migrate(widget.data.activities);

  /// 활동 칸에 도착할 것으로 보이는 시각. 그때 대부분 닫는 하위 칩을 흐리게 한다 (내 취향 편집은 약속 시간이 없어서 null).
  late final DateTime? _activityAt = widget.editingProfile ? null : _plannedActivityStart(widget.data);

  static DateTime? _plannedActivityStart(CourseFlowData data) {
    try {
      return CourseApiService().plannedActivityStart(data);
    } catch (_) {
      return null; // 시각을 못 정하면 흐리게 하지 않는다
    }
  }

  /// 칸별 자리 조건 (저장 값: '식사:단체석', '주차'. [PlaceConditionPicker])
  final Set<String> _conditions = {};

  /// 카페 종류 ('동네' / '프랜차이즈', null이면 상관없음). 자리 조건 카페 줄 옆에서 고른다 (2026-12-08 약속 정보 화면에서 옮김)
  late String? _cafeKind = SurveyValues.cafeKind(widget.data.cafeKind);

  String? _budget;

  /// 못 먹는 음식 · 알레르기
  final Set<String> _dietary = {};
  late String _dietaryNote = widget.data.dietaryNote;

  /// 고른 못 먹는 음식이 '조금도 안 돼요(알레르기)'인지. 기본은 '주메뉴만 피하면 돼요' (2026-12-07)
  late bool _dietaryStrict = widget.data.dietaryStrict;

  static const int _maxPriority = 3;

  @override
  void initState() {
    super.initState();

    _food = List.of(widget.data.foodTypes);
    _dietary.addAll(widget.data.dietaryRestrictions);
    _conditions.addAll(widget.data.conditions);
    _priority.addAll(widget.data.priorities);

    // 예전 선택지('~1만원')는 비운다 (저장한 취향은 읽을 때 이미 옮겨진다)
    _budget = OptionSets.budgets.contains(widget.data.budget) ? widget.data.budget : null;
    _loadHealthConsent();
  }

  /// 건강 정보(못 먹는 음식·알레르기) 동의 (2026-12-08 보안 점검). 읽기 전에는 null — 질문을 숨긴 채 기다린다.
  /// 동의하지 않았으면 질문 대신 [HealthConsentCard]를 보이고, 넘겨받은 값도 저장하지 않는다.
  bool? _health = ConsentService().cached?.health;

  Future<void> _loadHealthConsent() async {
    if (!ConsentService().hasAccount) {
      // 로그인 전(화면 테스트 등): 질문은 보인다. 저장은 로그인 뒤에만 되고 서버 규칙이 동의를 다시 본다
      _health = true;
      return;
    }
    try {
      final status = await ConsentService().load();
      if (!mounted) return;
      setState(() => _health = status.health);
    } catch (e) {
      debugPrint('건강 정보 동의 확인 실패: $e');
      if (mounted) setState(() => _health = false);
    }
  }

  // 2026-11-24 버그 점검 H5: 첫 단계에서 고른 코스 구성에 맞는 질문만 묻는다.
  // 코스 구성을 안 골랐으면(AI가 정함) 또는 내 취향 편집이면 전부 묻는다. 우선순위·예산은 늘 묻는다.
  // 자리 조건은 코스에 있는 칸(식사·카페·술집)만 묻는다 ([PlaceConditionPicker.slotsFor]).
  List<String> get _slots => widget.data.courseSlots;

  /// 음식 취향: 식사·술집 칸이 있을 때만
  bool get _askFood =>
      widget.editingProfile || _slots.isEmpty || _slots.contains('식사') || _slots.contains('술집');

  /// 하고 싶은 활동: 활동 칸이 있을 때만
  bool get _askActivity => widget.editingProfile || _slots.isEmpty || _slots.contains('활동');

  /// 2026-11-24 버그 점검 H5: '못 먹는 음식'은 먹는 칸(식사·카페·술집)이 있을 때만 묻는다. 활동만 고르면 숨긴다.
  /// (숨겨도 예전에 적은 답은 지우지 않는다. 알레르기는 남아 있어도 해가 없고, 잃으면 위험하다)
  bool get _askDietary =>
      widget.editingProfile || _slots.isEmpty || _slots.any(const ['식사', '카페', '술집'].contains);

  /// 자리 조건을 물을 칸 (식사·카페·술집 중 코스에 있는 칸)
  List<String> get _conditionSlots =>
      PlaceConditionPicker.slotsFor(_slots, all: widget.editingProfile);

  /// 보이는 질문만 필수
  bool get _canProceed =>
      (!_askFood || _food.isNotEmpty) &&
          _priority.isNotEmpty &&
          _budget != null;

  void _togglePriority(String option) {
    setState(() {
      if (_priority.contains(option)) {
        _priority.remove(option);
      } else if (_priority.length < _maxPriority) {
        _priority.add(option);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              '우선순위는 최대 3개까지 선택할 수 있어요',
            ),
            duration: Duration(seconds: 1),
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return StepScaffold(
      title: widget.retake
          ? '취향 다시 고르기'
          : widget.signUp
              ? '회원가입'
              : widget.editingProfile
                  ? '내 취향 편집'
                  : '취향 선택',
      stepIndex: widget.stepIndex,
      stepTotal: widget.stepTotal,
      // M31: 내 취향 편집은 흐름 중간(취향 등록하러 가기)에서도 열려서, 닫기로 흐름 전체를 닫지 않게 뒤로만 둔다.
      showClose: !widget.editingProfile,

      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),

            // 제목
            const Text(
              '어떤 취향을 선호하시나요?',
              style: AppText.title1,
            ),

            const SizedBox(height: 6),

            // 설명
            Text(
              widget.retake
                  ? '설문이 더 자세해졌어요. 한 번만 다시 골라 주세요.\n'
                      '전에 고른 답은 채워 뒀어요.'
                  : widget.signUp
                      ? '취향까지 고르면 가입이 끝나요.\n'
                          '마이페이지에서 언제든 바꿀 수 있어요.'
                      : '선호하는 취향을 선택하면\n'
                          '더 딱 맞는 코스를 추천해드려요!',
              style: AppText.label,
            ),

            const SizedBox(height: 20),

            // =========================
            // 음식 취향 (식사·술집 칸이 있을 때만)
            // =========================
            if (_askFood) ...[
              // 2026-12-08: 누른 순서가 1·2·3순위, 고른 음식 아래에 세부 종류 (칩 아래 칸에 직접 적을 수도 있다)
              const SectionTitle(
                title: '음식 취향',
                hint: '(1~3순위)',
              ),

              FoodPicker(
                selected: _food,
                onChanged: (values) => setState(() => _food = values),
              ),

              const SizedBox(height: 20),
            ],

            // =========================
            // 못 먹는 음식 · 알레르기 (먹는 칸이 있을 때만, 음식 취향 바로 아래)
            // =========================
            if (_askDietary && _health != true) ...[
              const SectionTitle(
                title: '못 먹는 음식 · 알레르기',
                hint: '(선택)',
              ),
              if (_health == false) HealthConsentCard(onAgreed: () => setState(() => _health = true)),
              const SizedBox(height: 20),
            ],
            if (_askDietary && _health == true) ...[
              const SectionTitle(
                title: '못 먹는 음식 · 알레르기',
                hint: '(선택)',
              ),

              const Text(
                '그 음식이 주메뉴인 가게는 추천에서 빼드려요',
                style: AppText.label,
              ),

              const SizedBox(height: 12),

              OptionChips(
                options: OptionSets.dietaryRestrictions,
                selected: _dietary,
                onToggle: (o) => setState(() {
                  _dietary.contains(o) ? _dietary.remove(o) : _dietary.add(o);
                }),
              ),

              // 고른 음식이 있으면 얼마나 피할지 하나 (2026-12-07). 알레르기면 그 재료를 많이 쓰는 업종까지 뺀다
              if (_dietary.isNotEmpty) ...[
                const SizedBox(height: 16),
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

              const SizedBox(height: 12),

              CustomNoteField(
                hintText: '그 밖에 못 먹는 음식이 있나요?\n예: 오이, 가지',
                initialValue: _dietaryNote,
                onChanged: (value) => _dietaryNote = value,
              ),

              const SizedBox(height: 20),
            ],

            // =========================
            // 자리 조건 (칸마다 하나, 선택. 코스에 있는 칸만)
            // =========================
            if (_conditionSlots.isNotEmpty) ...[
              const SectionTitle(
                title: '자리 조건',
                hint: '(선택, 칸마다 하나)',
              ),

              const Text(
                '카카오맵 정보와 후기로 맞는 곳을 먼저 찾아요',
                style: AppText.label,
              ),

              const SizedBox(height: 12),

              PlaceConditionPicker(
                slots: _conditionSlots,
                selected: _conditions,
                // 혼자면 단체석은 묻지 않는다 (2026-12-07). 내 취향 편집에서는 다 보여 준다
                hidden: !widget.editingProfile && widget.data.withWhom.contains('혼자')
                    ? PlaceConditions.notForSolo
                    : const {},
                onChanged: () => setState(() {}),
                cafeKind: _cafeKind,
                onCafeKindChanged: (kind) => setState(() => _cafeKind = kind),
              ),

              const SizedBox(height: 20),
            ],

            // =========================
            // 하고 싶은 활동 (고르지 않아도 된다. 활동 칸이 있을 때만)
            // =========================
            if (_askActivity) ...[
              const SectionTitle(
                title: '하고 싶은 활동',
                hint: '(선택, 복수 선택 가능)',
              ),

              // 2026-12-03 활동 세분화 A안: 대분류를 누르면 그 자리에서 하위가 펼쳐진다 (안 고르면 '알아서')
              ActivityPicker(
                selected: _activity,
                band: _activityAt == null ? null : ActivityCatalog.bandAt(_activityAt!),
                timeLabel: _activityAt == null ? null : ActivityPicker.timeLabelOf(_activityAt!),
                onChanged: (values) => setState(() => _activity = values),
              ),

              const SizedBox(height: 20),
            ],

            // =========================
            // 우선순위
            // =========================
            const SectionTitle(
              title: '우선순위',
              hint: '(최대 3개 선택)',
            ),

            OptionChips(
              options: OptionSets.priorities,
              selected: _priority,

              onToggle: _togglePriority,
            ),

            const SizedBox(height: 20),

            // =========================
            // 예산 범위
            // =========================
            const SectionTitle(
              title: '예산 범위',
              hint: '(1인 기준)',
            ),

            OptionChips(
              options: OptionSets.budgets,
              selected: _budget == null
                  ? {}
                  : {_budget!},

              onToggle: (o) {
                setState(() {
                  _budget = (_budget == o)
                      ? null
                      : o;
                });
              },
            ),

            const SizedBox(height: 16),
          ],
        ),
      ),

      // =========================
      // 다음 버튼
      // =========================
      bottomButton: PrimaryButton(
        label: '다음',

        onPressed: _canProceed
            ? () async {
          // 묻지 않은 질문의 예전 답(뒤로 가서 코스 구성을 바꾼 경우)은 AI·코스 이름에 쓰이지 않게 비운다.
          widget.data
            ..foodTypes.clear()
            ..foodTypes.addAll(_askFood ? _food : const <String>[])
            // 코스에 없는 칸의 조건도 지우지 않는다 (엔진·AI는 코스에 있는 칸의 조건만 쓴다. 내 취향에 저장한 값을 잃지 않게)
            ..conditions.clear()
            ..conditions.addAll(PlaceConditions.sanitize(_conditions))
            // 카페 줄을 묻지 않았으면 처음 값 그대로 (내 취향에 저장한 값을 잃지 않게)
            ..cafeKind = _cafeKind
            ..activities.clear()
            ..activities.addAll(_askActivity ? _activity : const <String>[])
            ..priorities.clear()
            ..priorities.addAll(_priority)
            ..budget = _budget
            // 묻지 않았어도 예전에 적은 못 먹는 음식은 그대로 둔다 (처음 값으로 채워 둬서 같은 값이 다시 들어간다)
            // 건강 정보에 동의하지 않았으면 저장하지 않는다 (2026-12-08 보안 점검)
            ..dietaryRestrictions.clear()
            ..dietaryRestrictions.addAll(_health == true ? _dietary : const <String>{})
            ..dietaryNote = _health == true ? _dietaryNote.trim() : ''
            // '조금도 안 돼요(알레르기)'면 고른 못 먹는 음식 전부 (고른 것이 없으면 비운다)
            ..strictDietary.clear()
            ..strictDietary.addAll(_health == true && _dietaryStrict ? _dietary : const <String>[]);

          final saved = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => AvoidScreen(
                data: widget.data,
                stepIndex:
                widget.stepIndex + 1,
                stepTotal:
                widget.stepTotal,
                editingProfile:
                widget.editingProfile,
                signUp: widget.signUp,
                retake: widget.retake,
              ),
            ),
          );
          // 내 취향 편집·가입 마무리: 피할 요소까지 저장했으면 이 화면도 닫고 연 쪽에 알린다.
          if (saved == true && widget.editingProfile && context.mounted) {
            Navigator.of(context).pop(true);
          }
        }
            : null,
      ),
    );
  }
}