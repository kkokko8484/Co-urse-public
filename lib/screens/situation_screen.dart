import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../data/dummy_data.dart';
import '../models/models.dart';
import '../services/preference_service.dart';
import '../widgets/option_grid.dart';
import '../widgets/primary_button.dart';
import '../widgets/step_scaffold.dart';
import 'preference_choice_screen.dart';
import 'preference_screen.dart';

/// 두 흐름 공통 단계: 어떤 상황인가요? (단일 선택)
class SituationScreen extends StatefulWidget {
  final CourseFlowData data;
  final int stepIndex;
  final int stepTotal;

  const SituationScreen({
    super.key,
    required this.data,
    required this.stepIndex,
    required this.stepTotal,
  });

  @override
  State<SituationScreen> createState() => _SituationScreenState();
}

class _SituationScreenState extends State<SituationScreen> {
  String? _selected;

  final PreferenceService _preferenceService = PreferenceService();

  @override
  void initState() {
    super.initState();
    _selected = widget.data.situation;
  }

  /// 로그인 사용자는 '기존 취향 / 새로 설문' 분기 화면으로,
  /// 로그인 안 한 사용자는 바로 취향 설문으로 간다.
  void _next() {
    widget.data.situation = _selected;

    final nextStep = widget.stepIndex + 1;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _preferenceService.isLoggedIn
            ? PreferenceChoiceScreen(
                data: widget.data,
                stepIndex: nextStep,
                stepTotal: widget.stepTotal,
              )
            : PreferenceScreen(
                data: widget.data,
                stepIndex: nextStep,
                stepTotal: widget.stepTotal,
              ),
      ),
    );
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
            // 제목
            const SizedBox(height: 8),

            const Text(
              '어떤 상황인가요?',
              style: AppText.title1,
            ),

            const SizedBox(height: 6),

            const Text(
              '상황을 선택하면\n더 잘 맞는 코스를 추천해드려요!',
              style: AppText.label,
            ),

            const SizedBox(height: 20),

            // 상황 선택 버튼
            OptionGrid(
              options: OptionSets.situations,
              selected: _selected == null ? {} : {_selected!},

              onToggle: (o) => setState(() {
                _selected = (_selected == o) ? null : o;
              }),
            ),

            const SizedBox(height: 14),

            // 기타 입력
            const CustomNoteField(
              hintText: '기타를 선택하셨나요?\n예) 부모님 생신, 동호회 모임 등',
            ),

            const SizedBox(height: 16),
          ],
        ),
      ),

      bottomButton: PrimaryButton(
        label: '다음',
        onPressed: _selected == null ? null : _next,
      ),
    );
  }
}