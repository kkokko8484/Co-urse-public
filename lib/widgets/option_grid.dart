import 'package:flutter/material.dart';
import '../app_colors.dart';
import 'selectable_chip.dart';

/// 설문 선택지를 알약 칩으로 줄줄이 보여 주는 공통 위젯.
/// 칩은 글자 길이만큼 넓고, 한 줄이 차면 다음 줄로 넘어간다.
class OptionChips extends StatelessWidget {
  final List<String> options;
  final Set<String> selected;
  final ValueChanged<String> onToggle;

  /// 칩에 보여 줄 글 (저장 값과 다를 때, 예: 자리 조건 '룸' → '프라이빗룸'). 없으면 값 그대로
  final String Function(String)? labelOf;

  const OptionChips({
    super.key,
    required this.options,
    required this.selected,
    required this.onToggle,
    this.labelOf,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 10,
      children: [
        for (final option in options)
          SelectableChip(
            label: labelOf?.call(option) ?? option,
            selected: selected.contains(option),
            onTap: () => onToggle(option),
          ),
      ],
    );
  }
}

// 음식 취향 고르기는 FoodPicker(food_picker.dart)로 옮겼다 (2026-12-08: 1·2·3순위 + 세부 종류). 직접 적는 칸은 아래 CustomNoteField.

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