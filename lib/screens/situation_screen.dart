import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../data/dummy_data.dart';
import '../models/models.dart';
import '../services/preference_service.dart';
import '../widgets/option_grid.dart';
import '../widgets/primary_button.dart';
import '../widgets/situation_description.dart';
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

  /// 아래 입력칸에 직접 적은 말 (예: "부모님 생신"). AI에게는 '기타' 대신 이 말을 보낸다.
  late String _note = widget.data.situationNote;

  /// '다음'을 누를 때 만든다. (Firebase를 쓰는 서비스라, 화면만 띄우는 테스트에서도 열리게 미뤄 둔다. 2026-11-25 사용 테스트 S12)
  late final PreferenceService _preferenceService = PreferenceService();

  @override
  void initState() {
    super.initState();
    _selected = widget.data.situation;
  }

  /// 로그인 사용자는 '기존 취향 / 새로 설문' 분기 화면으로,
  /// 로그인 안 한 사용자는 바로 취향 설문으로 간다.
  void _next() {
    widget.data.situation = _selected;
    widget.data.situationNote = _note.trim();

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

  /// 고른 상황 칩의 뜻 한 줄 (2026-11-25 사용 테스트 S12: 비슷해 보이는 칩끼리 헷갈리지 않게)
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

            // 2026-12-09 모임 만들기 가독성 B안을 상황별에도: 두 줄 설명을 한 줄로
            const Text('상황에 맞춰 코스를 짜 드려요', style: AppText.label),

            const SizedBox(height: 20),

            // 상황 선택 버튼
            OptionChips(
              options: OptionSets.situations,
              selected: _selected == null ? {} : {_selected!},

              onToggle: (o) => setState(() {
                _selected = (_selected == o) ? null : o;
              }),
            ),

            // S12: 고른 칩 아래에 그 상황의 뜻 한 줄. 모임 만들기처럼 주황 상자 없이 회색 한 줄 (2026-12-09)
            SituationDescription(situation: _selected, plain: true),

            const SizedBox(height: 14),

            // 직접 적는 칸: 기타는 어떤 상황인지, 다른 칩이면 무슨 날인지 (2026-12-03 생일·기념일 칩을 '축하할 날'로 합쳐서,
            // "생일"·"기념일"이라고 적으면 AI에게 '축하할 날 (생일)'로 가고 코스 이름 끝말도 그 말이 된다)
            CustomNoteField(
              hintText: '무슨 날인지 적어 주셔도 좋아요\n예) 생일, 100일, 합격 축하, 동호회 모임',
              initialValue: _note,
              onChanged: (value) => setState(() {
                _note = value;
                // 아무것도 안 고르고 적기만 하면 '기타'를 고른 것으로 본다
                if (value.trim().isNotEmpty && _selected == null) _selected = '기타';
              }),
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