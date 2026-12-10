import 'package:flutter/material.dart';

import '../app_colors.dart';

/// 응답·투표 상태 배지 (모임 참여자 목록). 끝났으면 초록, 아직이면 회색.
/// 이모티콘(✅ ⏳)은 폰마다 모양이 달라 앱 아이콘과 어울리지 않아서 글자 배지로 둔다.
class StatusBadge extends StatelessWidget {
  final String label;
  final bool done;

  const StatusBadge({super.key, required this.label, required this.done});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        color: done ? AppColors.successSoft : AppColors.surface,
      ),
      child: Text(
        label,
        style: AppText.small.copyWith(
          fontWeight: FontWeight.w600,
          color: done ? AppColors.success : AppColors.textSecondary,
        ),
      ),
    );
  }
}
