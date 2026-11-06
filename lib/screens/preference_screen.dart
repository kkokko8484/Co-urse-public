import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../data/dummy_data.dart';
import '../models/models.dart';
import '../widgets/option_grid.dart';
import '../widgets/primary_button.dart';
import '../widgets/step_scaffold.dart';
import 'avoid_screen.dart';

/// 두 흐름 공통 단계: 어떤 취향을 선호하시나요?
/// (음식 취향 / 분위기 / 하고 싶은 활동 / 우선순위 / 예산 범위)
class PreferenceScreen extends StatefulWidget {
  final CourseFlowData data;
  final int stepIndex;
  final int stepTotal;

  /// 마이페이지 '내 취향' 편집 모드
  final bool editingProfile;

  const PreferenceScreen({
    super.key,
    required this.data,
    required this.stepIndex,
    required this.stepTotal,
    this.editingProfile = false,
  });

  @override
  State<PreferenceScreen> createState() => _PreferenceScreenState();
}

class _PreferenceScreenState extends State<PreferenceScreen> {
  final Set<String> _food = {};
  final Set<String> _mood = {};
  final Set<String> _activity = {};
  final Set<String> _priority = {};

  String? _budget;

  static const int _maxPriority = 3;

  @override
  void initState() {
    super.initState();

    _food.addAll(widget.data.foodTypes);
    _mood.addAll(widget.data.moods);
    _activity.addAll(widget.data.activities);
    _priority.addAll(widget.data.priorities);

    _budget = widget.data.budget;
  }

  bool get _canProceed =>
      _food.isNotEmpty &&
          _mood.isNotEmpty &&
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
      title: widget.editingProfile ? '내 취향 편집' : '취향 선택',
      stepIndex: widget.stepIndex,
      stepTotal: widget.stepTotal,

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
            const Text(
              '선호하는 취향을 선택하면\n'
                  '더 딱 맞는 코스를 추천해드려요!',
              style: AppText.label,
            ),

            const SizedBox(height: 20),

            // =========================
            // 음식 취향
            // =========================
            const SectionTitle(
              title: '음식 취향',
              hint: '(복수 선택 가능)',
            ),

            // 끝의 '기타'를 누르면 다른 음식을 직접 적는다.
            FoodChoiceGrid(
              options: OptionSets.foodTypes,
              selected: _food,
              onChanged: () => setState(() {}),
            ),

            const SizedBox(height: 20),

            // =========================
            // 분위기
            // =========================
            const SectionTitle(
              title: '분위기',
              hint: '(복수 선택 가능)',
            ),

            OptionGrid(
              options: OptionSets.moods,
              selected: _mood,
              crossAxisCount: 4,

              childAspectRatio: 1.75,

              onToggle: (o) {
                setState(() {
                  if (_mood.contains(o)) {
                    _mood.remove(o);
                  } else {
                    _mood.add(o);
                  }
                });
              },
            ),

            const SizedBox(height: 20),

            // =========================
            // 하고 싶은 활동 (고르지 않아도 된다)
            // =========================
            const SectionTitle(
              title: '하고 싶은 활동',
              hint: '(선택, 복수 선택 가능)',
            ),

            OptionGrid(
              options: OptionSets.activities,
              selected: _activity,
              crossAxisCount: 4,

              childAspectRatio: 1.75,

              onToggle: (o) {
                setState(() {
                  if (_activity.contains(o)) {
                    _activity.remove(o);
                  } else {
                    _activity.add(o);
                  }
                });
              },
            ),

            const SizedBox(height: 20),

            // =========================
            // 우선순위
            // =========================
            const SectionTitle(
              title: '우선순위',
              hint: '(최대 3개 선택)',
            ),

            OptionGrid(
              options: OptionSets.priorities,
              selected: _priority,
              crossAxisCount: 4,

              childAspectRatio: 1.75,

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

            OptionGrid(
              options: OptionSets.budgets,
              selected: _budget == null
                  ? {}
                  : {_budget!},
              crossAxisCount: 4,

              childAspectRatio: 1.75,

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
            ? () {
          widget.data
            ..foodTypes.clear()
            ..foodTypes.addAll(_food)
            ..moods.clear()
            ..moods.addAll(_mood)
            ..activities.clear()
            ..activities.addAll(_activity)
            ..priorities.clear()
            ..priorities.addAll(_priority)
            ..budget = _budget;

          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => AvoidScreen(
                data: widget.data,
                stepIndex:
                widget.stepIndex + 1,
                stepTotal:
                widget.stepTotal,
                editingProfile:
                widget.editingProfile,
              ),
            ),
          );
        }
            : null,
      ),
    );
  }
}