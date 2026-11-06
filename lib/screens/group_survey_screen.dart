import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../data/dummy_data.dart';
import '../models/models.dart';
import '../services/group_service.dart';
import '../services/preference_service.dart';
import '../widgets/option_grid.dart';
import '../widgets/primary_button.dart';
import 'group_lobby_screen.dart';

/// 모임 취향 설문: 한 화면에 5문항 (먹고 싶은 것 / 분위기 / 예산 / 못 먹는 것 / 피하고 싶은 것) + 한 줄 메모.
/// 회원이면 '내 취향으로 한 번에' 제출할 수 있다.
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

  final Set<String> _food = {};
  final Set<String> _mood = {};
  final Set<String> _activity = {};
  final Set<String> _dietary = {};
  final Set<String> _avoid = {};
  String? _budget;
  String _note = '';

  /// 마이페이지에 저장된 '내 취향' (회원만)
  UserPreferences? _saved;

  bool _loading = true;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 이미 응답했으면 그 응답을, 아니면 '내 취향'을 미리 채운다.
  Future<void> _load() async {
    try {
      final answer = await _groupService.loadMyAnswer(widget.sessionId);
      final saved = await _preferenceService.load();

      final prefill = answer?.preferences ?? saved;
      if (prefill != null) {
        _food.addAll(prefill.foodTypes);
        _mood.addAll(prefill.moods);
        _activity.addAll(prefill.activities);
        _dietary.addAll(prefill.dietaryRestrictions);
        _avoid.addAll(prefill.avoidFactors);
        _budget = prefill.budget;
      }
      _note = answer?.note ?? '';
      _saved = saved;
    } catch (e) {
      debugPrint('설문 미리 채우기 실패: $e');
    }

    if (mounted) setState(() => _loading = false);
  }

  void _toggle(Set<String> set, String option) {
    setState(() => set.contains(option) ? set.remove(option) : set.add(option));
  }

  Future<void> _submit(UserPreferences preferences) async {
    if (_submitting) return;
    setState(() => _submitting = true);

    try {
      await _groupService.submitAnswer(
        sessionId: widget.sessionId,
        preferences: preferences,
        note: _note,
      );
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('응답 완료! 모두 응답하면 후보 코스를 보여드릴게요.'),
        ),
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
    // 이번 모임용 응답. 우선순위는 개인 '내 취향'에만 있는 항목이라
    // 저장된 값이 있으면 그대로 함께 넘긴다.
    _submit(UserPreferences(
      foodTypes: _food.toList(),
      moods: _mood.toList(),
      activities: _activity.toList(),
      budget: _budget,
      dietaryRestrictions: _dietary.toList(),
      priorities: _saved?.priorities ?? const [],
      avoidFactors: _avoid.toList(),
      dietaryNote: _saved?.dietaryNote ?? '',
    ));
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
                  if (saved != null) ...[
                    const SizedBox(height: 16),
                    InkWell(
                      onTap: _submitting ? null : () => _submit(saved),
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
                  _section('먹고 싶은 음식', '1개 이상'),
                  // 끝의 '기타'를 누르면 다른 음식을 직접 적는다.
                  FoodChoiceGrid(
                    options: OptionSets.foodTypes,
                    selected: _food,
                    onChanged: () => setState(() {}),
                  ),
                  _section('원하는 분위기', '선택'),
                  OptionGrid(
                    options: OptionSets.moods,
                    selected: _mood,
                    crossAxisCount: 4,
                    childAspectRatio: 1.75,
                    onToggle: (o) => _toggle(_mood, o),
                  ),
                  _section('하고 싶은 활동', '선택'),
                  OptionGrid(
                    options: OptionSets.activities,
                    selected: _activity,
                    crossAxisCount: 4,
                    childAspectRatio: 1.75,
                    onToggle: (o) => _toggle(_activity, o),
                  ),
                  _section('1인 예산', '선택'),
                  OptionGrid(
                    options: OptionSets.budgets,
                    selected: _budget == null ? {} : {_budget!},
                    crossAxisCount: 4,
                    childAspectRatio: 1.75,
                    onToggle: (o) => setState(() => _budget = _budget == o ? null : o),
                  ),
                  _section('못 먹는 음식 · 알레르기', '선택'),
                  OptionGrid(
                    options: OptionSets.dietaryRestrictions,
                    selected: _dietary,
                    childAspectRatio: 2.4,
                    onToggle: (o) => _toggle(_dietary, o),
                  ),
                  _section('피하고 싶은 것', '선택'),
                  OptionGrid(
                    options: OptionSets.avoidFactors,
                    selected: _avoid,
                    crossAxisCount: 2,
                    childAspectRatio: 3.6,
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
                onPressed: _food.isEmpty || _submitting || _loading ? null : _submitSurvey,
              ),
              if (widget.afterJoin)
                TextButton(
                  onPressed: _submitting ? null : _leave,
                  child: const Text('나중에 할게요'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
