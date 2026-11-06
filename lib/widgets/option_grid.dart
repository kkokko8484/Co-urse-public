import 'package:flutter/material.dart';
import '../app_colors.dart';
import 'selectable_chip.dart';

/// 선택지를 그리드 형태로 보여주는 공통 위젯
class OptionGrid extends StatelessWidget {
  final List<String> options;
  final Set<String> selected;
  final ValueChanged<String> onToggle;

  /// 한 줄에 몇 개를 보여줄지
  final int crossAxisCount;

  /// 버튼 가로/세로 비율
  ///
  /// SituationScreen → 1.15 (큰 버튼)
  /// PreferenceScreen → 1.75 (작고 납작한 버튼)
  final double childAspectRatio;

  const OptionGrid({
    super.key,
    required this.options,
    required this.selected,
    required this.onToggle,
    this.crossAxisCount = 3,
    this.childAspectRatio = 1.15,
  });

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: options.length,

      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,

        // 가로 간격
        crossAxisSpacing: 10,

        // 세로 간격
        mainAxisSpacing: 10,

        // 버튼 비율
        childAspectRatio: childAspectRatio,
      ),

      itemBuilder: (context, index) {
        final option = options[index];

        return SelectableChip(
          label: option,
          selected: selected.contains(option),
          onTap: () => onToggle(option),
        );
      },
    );
  }
}

/// 음식 취향 고르기: 정해진 음식 칩 + 끝에 '기타' 칩.
/// '기타'를 누르면 아래에 입력칸이 열리고, 적은 음식(쉼표로 여러 개)은 칩과 같은 목록([selected])에 들어간다.
/// 예: 아시아 + "마라탕, 곱창" → {아시아, 마라탕, 곱창}. '기타'를 다시 누르면 적은 음식은 빠진다.
class FoodChoiceGrid extends StatefulWidget {
  final List<String> options;
  final Set<String> selected;
  final VoidCallback onChanged;

  const FoodChoiceGrid({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  static const other = '기타';

  @override
  State<FoodChoiceGrid> createState() => _FoodChoiceGridState();
}

class _FoodChoiceGridState extends State<FoodChoiceGrid> {
  /// 정해진 칩에 없는 음식 = 직접 적은 음식
  List<String> get _typed =>
      widget.selected.where((f) => !widget.options.contains(f)).toList();

  late bool _otherOpen = _typed.isNotEmpty;

  void _onTap(String option) {
    setState(() {
      if (option == FoodChoiceGrid.other) {
        _otherOpen = !_otherOpen;
        if (!_otherOpen) widget.selected.removeAll(_typed);
      } else if (!widget.selected.remove(option)) {
        widget.selected.add(option);
      }
    });
    widget.onChanged();
  }

  void _onTyped(String text) {
    widget.selected
      ..removeAll(_typed)
      ..addAll(text
          .split(RegExp(r'[,，·]'))
          .map((f) => f.trim())
          .where((f) => f.isNotEmpty && f != FoodChoiceGrid.other));
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OptionGrid(
          options: [...widget.options, FoodChoiceGrid.other],
          selected: {...widget.selected, if (_otherOpen) FoodChoiceGrid.other},
          crossAxisCount: 4,
          childAspectRatio: 1.75,
          onToggle: _onTap,
        ),
        if (_otherOpen) ...[
          const SizedBox(height: 10),
          CustomNoteField(
            hintText: '다른 먹고 싶은 음식이 있다면 적어 주세요\n예: 마라탕, 파스타, 곱창',
            initialValue: _typed.join(', '),
            onChanged: _onTyped,
          ),
        ],
      ],
    );
  }
}

/// 기타 항목 입력용 텍스트 필드
class CustomNoteField extends StatefulWidget {
  final String hintText;
  final int maxLength;
  final ValueChanged<String>? onChanged;
  final String initialValue;

  const CustomNoteField({
    super.key,
    required this.hintText,
    this.maxLength = 20,
    this.onChanged,
    this.initialValue = '',
  });

  @override
  State<CustomNoteField> createState() => _CustomNoteFieldState();
}

class _CustomNoteFieldState extends State<CustomNoteField> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      maxLength: widget.maxLength,
      maxLines: 2,

      onChanged: (value) {
        setState(() {});
        widget.onChanged?.call(value);
      },

      style: const TextStyle(fontSize: 15, color: AppColors.textPrimary),

      // 모양은 앱 기본 입력창(회색 채움, 테두리 없음)을 따른다.
      decoration: InputDecoration(
        hintText: widget.hintText,
        // 안내 글자도 선택지처럼 잘 보이게 (입력한 글자보다는 한 단계 연하게)
        hintStyle: const TextStyle(fontSize: 15, color: AppColors.textSecondary, height: 1.4),
        counterText: '${_controller.text.length}/${widget.maxLength}',
        counterStyle: AppText.small.copyWith(color: AppColors.textSecondary),
      ),
    );
  }
}