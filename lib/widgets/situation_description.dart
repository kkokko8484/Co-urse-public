import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../data/dummy_data.dart';

/// 고른 상황 칩 아래에 그 상황의 뜻 한 줄 (예: "축하할 날 · 생일·기념일·합격처럼 축하할 일이 있는 날").
/// 혼자 코스의 상황 화면과 모임 만들기 화면이 같이 쓴다. (2026-11-25 사용 테스트 S12)
/// 설명이 없는 상황이면 아무것도 그리지 않는다.
class SituationDescription extends StatelessWidget {
  final String? situation;

  /// 주황 상자 없이 뜻만 회색 한 줄로 (2026-12-08 모임 만들기 가독성 B안: "특별한 일 없이 편하게 만나는 날",
  /// 2026-12-09부터 상황별 코스의 상황 화면도)
  final bool plain;

  const SituationDescription({super.key, required this.situation, this.plain = false});

  @override
  Widget build(BuildContext context) {
    final situation = this.situation;
    final description = situation == null ? null : OptionSets.situationDescriptions[situation];
    if (situation == null || description == null) return const SizedBox.shrink();
    if (plain) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(description, style: AppText.caption),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.primarySoft,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Row(
          children: [
            const Icon(Icons.info_outline_rounded, size: 16, color: AppColors.primaryDark),
            const SizedBox(width: 6),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: situation,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: ' · $description'),
                  ],
                ),
                style: AppText.caption.copyWith(color: AppColors.primaryDark),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
