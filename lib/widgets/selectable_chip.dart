import 'package:flutter/material.dart';
import '../app_colors.dart';

/// 취향 선택 화면에서 쓰이는 토글 가능한 선택지 버튼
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

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),

      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),

        // Grid가 정해준 버튼 크기를 그대로 사용
        alignment: Alignment.center,

        // 선택 안 함: 흰 바탕 + 연한 테두리, 선택: 연한 주황 바탕 + 주황 테두리 (굵기는 같게)
        decoration: BoxDecoration(
          color: selected ? AppColors.primarySoft : AppColors.background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.divider,
          ),
        ),

        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 4,
          ),

          child: Text(
            label,
            textAlign: TextAlign.center,

            // 버튼 높이에 영향을 주지 않도록 한 줄
            maxLines: 1,
            overflow: TextOverflow.ellipsis,

            // 고르기 전에도 잘 읽히게 본문 글자(15, 진한 글자색). 고르면 주황 + 굵게
            style: TextStyle(
              fontSize: 15,
              fontWeight: selected
                  ? FontWeight.w600
                  : FontWeight.w500,
              color: selected
                  ? AppColors.primaryDark
                  : AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

/// 체크박스형 리스트 아이템
/// (피하고 싶은 요소 화면에서 사용)
class SelectableCheckRow extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const SelectableCheckRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),

      child: Container(
        margin: const EdgeInsets.only(bottom: 12),

        padding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),

        decoration: BoxDecoration(
          color: selected ? AppColors.primarySoft : AppColors.surfaceSubtle,
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),

        child: Row(
          children: [
            Icon(
              Icons.check_circle_rounded,
              color: selected ? AppColors.primary : AppColors.divider,
              size: 24,
            ),

            const SizedBox(width: 12),

            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: selected
                    ? FontWeight.w600
                    : FontWeight.w500,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}