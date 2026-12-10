import 'package:flutter/material.dart';
import '../app_colors.dart';

/// 설문에서 쓰는 토글 선택지: 알약 모양 칩.
/// - 줄바꿈 배치(OptionChips) 안에서는 글자 길이에 맞춰 줄어든다.
/// - 칸이 정해진 곳(시간·인원 버튼 줄)에서는 그 칸을 채우고 글자를 가운데 둔다.
/// 선택 안 함: 흰 바탕 + 연한 테두리, 선택: 연한 주황 바탕 + 주황 테두리 (굵기는 같게)
class SelectableChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const SelectableChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  static const _radius = BorderRadius.all(Radius.circular(999));

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: _radius,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        decoration: BoxDecoration(
          color: selected ? AppColors.primarySoft : AppColors.background,
          borderRadius: _radius,
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.divider,
          ),
        ),
        // 넓이·높이 배수 1: 자리가 남으면 글자 크기만큼, 칸이 정해지면 칸을 채우고 가운데.
        // 칸이 정해진 줄(예: 2시간·3시간·4시간·직접 선택)에서는 글자가 잘리지 않게 옆 여백을 줄인다.
        child: LayoutBuilder(
          builder: (context, constraints) => Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: constraints.hasTightWidth ? 6 : 16,
                vertical: 10,
              ),
              child: Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                // 고르기 전에도 잘 읽히게 본문 글자(15, 진한 글자색). 고르면 주황 + 굵게
                style: TextStyle(
                  fontSize: 15,
                  height: 1.3,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? AppColors.primaryDark : AppColors.textPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
