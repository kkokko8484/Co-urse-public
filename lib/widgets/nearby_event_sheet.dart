import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../screens/date_time_screen.dart';
import '../screens/login_required.dart';
import '../services/course_api_service.dart';
import '../services/nearby_event_service.dart';
import '../utils/kst.dart';
import 'primary_button.dart';

/// 행사 한 곳 자세히 (홈 '이번 주 근처 행사' 카드·전체 보기 목록에서)
/// 포스터 · 종류 · 기간 · 장소 · 요금 · 출처 / [자세히 보기] [여기서 코스 만들기]
Future<void> showNearbyEventSheet(BuildContext context, NearbyEvent event) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    builder: (sheetContext) => _NearbyEventSheet(event: event, hostContext: context),
  );
}

class _NearbyEventSheet extends StatelessWidget {
  final NearbyEvent event;

  /// 시트를 닫은 뒤 코스 만들기 화면을 열 화면
  final BuildContext hostContext;

  const _NearbyEventSheet({required this.event, required this.hostContext});

  DateTime get _today {
    final now = Kst.now();
    return DateTime(now.year, now.month, now.day);
  }

  /// 이 행사를 코스의 1번 장소로 넣고 '상황에 맞는 코스 추천받기'를 시작한다.
  /// 만나는 곳은 홈에서 고른 위치 그대로(없을 때만 행사장), 약속 날은 행사 날,
  /// 시작 시각은 행사 시간(알 수 있으면). 식사·카페는 행사장 근처에서 고른다.
  /// 회원 전용: 시트를 닫고, 로그인·가입을 마치면 이어서 시작한다.
  Future<void> _startCourse(BuildContext context) async {
    final today = _today;
    final data = CourseFlowData(mode: FlowMode.solo)
      ..meetingLocation = CourseApiServiceLocation.selectedLocation ?? event.location
      ..startPlace = event.toStartPlace(today)
      ..date = event.courseDate(today);
    final hint = event.startTimeHint;
    if (hint != null) data.startTime = hint;

    Navigator.of(context).pop();
    final member = await ensureMemberLogin(hostContext, feature: '코스 만들기는');
    if (!member || !hostContext.mounted) return;

    Navigator.of(hostContext).push(
      MaterialPageRoute(builder: (_) => DateTimeScreen(data: data, stepTotal: 6)),
    );
  }

  Future<void> _openLink(BuildContext context) async {
    final uri = Uri.tryParse(event.link);
    final opened = uri != null && await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('페이지를 열지 못했어요')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final today = _today;
    final maxHeight = MediaQuery.of(context).size.height * 0.88;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              // 위쪽 손잡이는 앱 테마(bottomSheetTheme.showDragHandle)가 그린다.
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 포스터는 잘리지 않게 통째로 (서울 행사는 세로 포스터, 관광공사 행사는 가로 사진)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                      child: Container(
                        height: 220,
                        width: double.infinity,
                        color: AppColors.surface,
                        child: event.imageUrl.isEmpty
                            ? _imageFallback()
                            : Image.network(
                                event.imageUrl,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => _imageFallback(),
                              ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _Chip(label: event.kind, strong: true),
                        _Chip(label: event.statusLabel(today)),
                        if (event.isFree == true) const _Chip(label: '무료'),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(event.title, style: AppText.title2),
                    const SizedBox(height: 14),
                    _InfoRow(
                      icon: Icons.calendar_today_rounded,
                      text: [event.periodLabel(today), if (event.time.isNotEmpty) event.time].join('\n'),
                    ),
                    _InfoRow(
                      icon: Icons.location_on_outlined,
                      text: [
                        if (event.place.isNotEmpty) event.place,
                        '${event.address.isNotEmpty ? event.address : event.area} · 여기서 ${event.distanceLabel}',
                      ].join('\n'),
                    ),
                    if (event.fee.isNotEmpty && event.isFree != true)
                      _InfoRow(icon: Icons.confirmation_number_outlined, text: event.fee),
                    const SizedBox(height: 6),
                    Text('정보 출처: ${event.sourceLabel}', style: AppText.small),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  if (event.link.isNotEmpty) ...[
                    Expanded(
                      child: PrimaryButton(
                        label: '자세히 보기',
                        outlined: true,
                        onPressed: () => _openLink(context),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    flex: 2,
                    child: PrimaryButton(
                      label: '이 행사로 코스 만들기',
                      onPressed: () => _startCourse(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _imageFallback() => const Center(
        child: Icon(Icons.local_activity_outlined, size: 40, color: AppColors.textTertiary),
      );
}

class _Chip extends StatelessWidget {
  final String label;
  final bool strong;

  const _Chip({required this.label, this.strong = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: strong ? AppColors.primarySoft : AppColors.surface,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: strong ? AppColors.primaryDark : AppColors.textSecondary,
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String text;

  const _InfoRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.textSecondary),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: AppText.body.copyWith(fontSize: 14, height: 1.5))),
        ],
      ),
    );
  }
}
