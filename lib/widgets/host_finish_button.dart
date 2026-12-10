import 'package:flutter/material.dart';

import '../app_colors.dart';

/// 방장만 보이는 '지금 마치기' 버튼 (2026-12-10).
/// 예전엔 가운데 주황 글씨 한 줄('방장: 의견 받기 지금 마치기')뿐이라 버튼인지 잘 안 보였다.
/// 연한 주황 바탕 상자 + 깃발 아이콘 + 굵은 제목 + 한 줄 설명 + 오른쪽 화살표로 누르는 곳임을 보여 준다.
class HostFinishButton extends StatelessWidget {
  /// 굵은 제목 (예: '의견 받기 지금 마치기')
  final String title;

  /// 아래 한 줄 설명 (예: '지금까지 낸 요청으로 바로 정해요')
  final String subtitle;

  /// null이면 누를 수 없는 회색 상자
  final VoidCallback? onPressed;

  /// 누른 뒤 기다리는 중이면 화살표 대신 돌림표
  final bool busy;

  const HostFinishButton({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onPressed,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    final tone = enabled ? AppColors.primary : AppColors.textTertiary;
    return Semantics(
      button: true,
      enabled: enabled,
      label: '방장 $title',
      child: Material(
        color: enabled ? AppColors.primarySoft : AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: BorderSide(color: enabled ? AppColors.primarySoftBorder : AppColors.divider),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: enabled ? AppColors.background : AppColors.dividerSoft,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.flag_rounded, size: 20, color: tone),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: enabled ? AppColors.primary : AppColors.textTertiary,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text('방장',
                                style: AppText.small.copyWith(color: Colors.white, fontWeight: FontWeight.w700)),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              title,
                              style: AppText.bodyStrong.copyWith(
                                color: enabled ? AppColors.textPrimary : AppColors.textTertiary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(subtitle, style: AppText.caption.copyWith(color: enabled ? null : AppColors.textTertiary)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                busy
                    ? const SizedBox(
                        width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary))
                    : Icon(Icons.chevron_right_rounded, size: 22, color: tone),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
