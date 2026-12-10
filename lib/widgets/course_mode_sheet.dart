import 'package:flutter/material.dart';

import '../app_colors.dart';

/// 장소 화면의 코스 시작 버튼 (탐색 장소 정보·AI 장소 찾기·홈 맛집 시트가 같이 쓴다).
/// 2026-12-03: [여기서 코스 만들기] [친구들과 여기서 만나기] 두 버튼을 이 버튼 하나로 줄이고,
/// 누르면 [showCourseModeSheet]에서 누구와 정할지 고른다.
const String startCourseHereLabel = '이 장소로 코스 짜기';

/// 아래 창의 두 길 이름: 홈 메인 카드와 같은 말 (2026-12-09)
const String soloModeTitle = '상황에 맞는 코스 추천받기';
const String groupModeTitle = '친구들과 함께 코스 만들기';

/// 장소에서 코스를 짤 때 누구와 정할지
enum CourseMode {
  /// 상황에 맞는 코스 추천받기: 상황에 맞는 코스 추천 흐름. 이 장소가 코스의 1번 장소가 된다.
  solo,

  /// 친구들과 함께 코스 만들기: 모임 만들기 흐름. 이 장소가 모임 코스의 1번 장소가 되고, 만날 곳은 방장이 정한다 (2026-12-10).
  group,
}

/// '이 장소로 코스 짜기'를 누르면 뜨는 아래 창 (2026-12-03 시안 1번: 아래 창 + 설명 줄).
/// 고르지 않고 닫으면 null. 로그인은 고른 뒤 각 흐름 앞에서 확인한다 (ensureMemberLogin).
Future<CourseMode?> showCourseModeSheet(BuildContext context, {required String placeName}) {
  return showModalBottomSheet<CourseMode>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 2026-12-09 사용자 결정 A안: 두 길은 홈 메인 카드와 같은 말로 (창 제목은 방금 누른 버튼 이름)
            const Text(startCourseHereLabel, style: AppText.title3),
            const SizedBox(height: 2),
            Text(
              placeName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption,
            ),
            const SizedBox(height: 16),
            // 홈의 두 카드와 같은 아이콘·색 (민트 = 혼자, 주황 = 모임)
            _ModeTile(
              icon: Icons.map_rounded,
              iconColor: AppColors.ai,
              iconBackground: AppColors.mintCardStart,
              title: soloModeTitle,
              subtitle: '이 장소를 첫 장소로 AI가 코스를 짜요',
              onTap: () => Navigator.of(sheetContext).pop(CourseMode.solo),
            ),
            const SizedBox(height: 10),
            _ModeTile(
              icon: Icons.groups_rounded,
              iconColor: AppColors.primaryText,
              iconBackground: AppColors.peachCardStart,
              title: groupModeTitle,
              subtitle: '이 장소를 포함한 코스를 친구들과 함께 정해요',
              onTap: () => Navigator.of(sheetContext).pop(CourseMode.group),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 고르기 한 줄: 아이콘 상자 · 이름 · 한 줄 설명 · 꺾쇠 (모임 입구 창의 줄과 같은 모양)
class _ModeTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBackground;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ModeTile({
    required this.icon,
    required this.iconColor,
    required this.iconBackground,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadius.lg);
    return Material(
      color: AppColors.background,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: AppColors.divider),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: iconBackground,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Icon(icon, size: 22, color: iconColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AppText.bodyStrong),
                    const SizedBox(height: 2),
                    Text(subtitle, style: AppText.caption),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}
