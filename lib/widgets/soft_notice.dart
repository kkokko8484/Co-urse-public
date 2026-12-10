import 'package:flutter/material.dart';
import '../app_colors.dart';

/// 연한 주황 안내 상자: i 아이콘 + 굵은 제목 + 설명 (+ 흰 알약 버튼).
/// 12/03 이동 시안: 만나는 곳 '운전하면 술은 못 마셔요', 모임 만들기 '6명이면 차 한 대로는 부족해요'.
class SoftNotice extends StatelessWidget {
  final String title;
  final String body;

  /// 상자 안 버튼 (예: 택시로 바꾸기). 없으면 버튼을 그리지 않는다.
  final String? actionLabel;
  final VoidCallback? onAction;

  const SoftNotice({
    super.key,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.info_outline_rounded, size: 16, color: AppColors.primaryText),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryText,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: const TextStyle(fontSize: 12, height: 1.45, color: AppColors.primaryText),
                ),
                if (actionLabel != null) ...[
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 32,
                    child: OutlinedButton(
                      onPressed: onAction,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primaryText,
                        backgroundColor: AppColors.background,
                        side: const BorderSide(color: AppColors.primarySoftBorder),
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        minimumSize: const Size(0, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      // 글자 스타일은 Text에 준다 (버튼 textStyle로 주면 테마 글꼴이 빠진다)
                      child: Text(
                        actionLabel!,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.primaryText,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
