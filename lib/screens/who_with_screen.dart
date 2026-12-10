import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../data/dummy_data.dart';
import '../models/models.dart';
import '../widgets/option_grid.dart';
import '../widgets/primary_button.dart';
import '../widgets/step_scaffold.dart';
import 'situation_screen.dart';

/// 상황 기반(솔로) 흐름 단계: 누구와 함께하나요?
class WhoWithScreen extends StatefulWidget {
  final CourseFlowData data;
  final int stepIndex;
  final int stepTotal;

  const WhoWithScreen({
    super.key,
    required this.data,
    required this.stepIndex,
    required this.stepTotal,
  });

  @override
  State<WhoWithScreen> createState() => _WhoWithScreenState();
}

class _WhoWithScreenState extends State<WhoWithScreen> {
  /// 고른 사람 하나. (2026-11-25 사용 테스트 S11: 피드백에 따라 하나만 고른다)
  /// 예전처럼 여러 개가 들어 있는 흐름이면 첫 번째만 쓴다.
  late String? _selected = widget.data.withWhom.firstOrNull;

  /// 아래 입력칸에 직접 적은 말 (예: "동호회 사람들"). AI에게는 '기타' 대신 이 말을 보낸다.
  late String _note = widget.data.withWhomNote;

  @override
  Widget build(BuildContext context) {
    final selected = _selected;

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
              '누구와 함께하나요?',
              style: AppText.title1,
            ),
            const SizedBox(height: 6),
            // S11: '복수 선택 가능' → 하나만
            const Text(
              '함께하는 사람을 하나만 골라 주세요.',
              style: AppText.label,
            ),
            const SizedBox(height: 20),
            OptionChips(
              options: OptionSets.withWhom,
              labelOf: OptionSets.withWhomShown,
              selected: selected == null ? {} : {selected},
              // S11: 다른 칩을 누르면 그 칩으로 바뀌고, 고른 칩을 다시 누르면 선택이 풀린다. (상황 화면과 같다)
              onToggle: (o) => setState(() {
                _selected = _selected == o ? null : o;
              }),
            ),
            const SizedBox(height: 16),
            CustomNoteField(
              // S11: 이미 칩으로 있는 '부모님'은 예시에서 뺐다.
              hintText: '기타를 선택하셨나요?\n예: 선후배, 형제, 동호회 모임 등',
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
        onPressed: selected == null
            ? null
            : () {
                widget.data.withWhom
                  ..clear()
                  ..add(selected);
                widget.data.withWhomNote = _note.trim();
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SituationScreen(
                      data: widget.data,
                      stepIndex: widget.stepIndex + 1,
                      stepTotal: widget.stepTotal,
                    ),
                  ),
                );
              },
      ),
    );
  }
}
