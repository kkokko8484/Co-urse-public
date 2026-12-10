import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_colors.dart';
import '../services/map_links.dart';
import '../services/reservation_hint.dart';
import 'primary_button.dart';

/// 카드 안 작은 [예약 필수]·[예약 추천] 표시 (2026-12-07, docs/specs/reservation.md). 누르면 [showReservationSheet].
class ReservationChip extends StatelessWidget {
  final ReservationHint hint;
  final VoidCallback onTap;

  const ReservationChip({super.key, required this.hint, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final must = hint.isMust;
    final color = must ? AppColors.primaryText : AppColors.textSecondary;
    return Semantics(
      button: true,
      label: '${hint.chipText}. 누르면 예약 방법',
      child: Material(
        color: must ? AppColors.primarySoft : AppColors.surface,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 6, 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.event_available_outlined, size: 14, color: color),
                const SizedBox(width: 4),
                Text(hint.chipText, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
                Icon(Icons.chevron_right_rounded, size: 14, color: color),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 예약 안내 창: 왜 예약하라는지 한 줄 + [네이버 지도에서 예약하기] [카카오맵에서 보기] (+ 전화번호를 알면 [전화])
/// 예약은 그 서비스에서 한다. 우리 앱은 가게 페이지를 열어 줄 뿐이다.
Future<void> showReservationSheet(
  BuildContext context, {
  required ReservationHint hint,
  required String name,
  String address = '',
  String placeUrl = '',
  double? lat,
  double? lng,
  String phone = '',
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.white,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl))),
    builder: (sheetContext) => ReservationSheet(
      hint: hint,
      name: name,
      address: address,
      placeUrl: placeUrl,
      lat: lat,
      lng: lng,
      phone: phone,
    ),
  );
}

class ReservationSheet extends StatelessWidget {
  final ReservationHint hint;
  final String name;
  final String address;
  final String placeUrl;
  final double? lat;
  final double? lng;
  final String phone;

  const ReservationSheet({
    super.key,
    required this.hint,
    required this.name,
    this.address = '',
    this.placeUrl = '',
    this.lat,
    this.lng,
    this.phone = '',
  });

  Future<void> _naver(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final opened = await MapLinks.openNaver(MapLinks.searchQuery(name, address));
    if (!opened) messenger?.showSnackBar(const SnackBar(content: Text('네이버 지도를 열지 못했어요.')));
  }

  Future<void> _open(BuildContext context, Uri uri, {bool inApp = false}) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: inApp ? LaunchMode.inAppBrowserView : LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('링크 열기 실패: $e');
    }
    if (!opened) messenger?.showSnackBar(const SnackBar(content: Text('링크를 열지 못했어요.')));
  }

  @override
  Widget build(BuildContext context) {
    final digits = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.event_available_outlined,
                    size: 22, color: hint.isMust ? AppColors.primary : AppColors.textSecondary),
                const SizedBox(width: 8),
                Expanded(child: Text(hint.title, style: AppText.title3)),
              ],
            ),
            const SizedBox(height: 4),
            Text(name, style: AppText.bodyStrong, maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: hint.isMust ? AppColors.primarySoft : AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Text(
                '${hint.because} 네이버 지도나 카카오맵 가게 페이지에 [예약] 버튼이 있으면 거기서 예약할 수 있어요.',
                style: AppText.caption.copyWith(color: hint.isMust ? AppColors.primaryText : AppColors.textSecondary),
              ),
            ),
            const SizedBox(height: 16),
            PrimaryButton(label: '네이버 지도에서 예약하기', onPressed: () => _naver(context)),
            const SizedBox(height: 8),
            PrimaryButton(
              label: '카카오맵에서 보기',
              outlined: true,
              onPressed: () => _open(
                context,
                MapLinks.kakao(name: name, placeUrl: placeUrl, lat: lat, lng: lng),
                inApp: true,
              ),
            ),
            if (digits.isNotEmpty) ...[
              const SizedBox(height: 8),
              PrimaryButton(
                label: '전화로 예약하기',
                outlined: true,
                onPressed: () => _open(context, Uri.parse('tel:$digits')),
              ),
            ],
            const SizedBox(height: 12),
            const Text('블로그 후기로 짐작한 거예요. 가게 사정에 따라 다를 수 있어요.', style: AppText.small),
          ],
        ),
      ),
    );
  }
}
