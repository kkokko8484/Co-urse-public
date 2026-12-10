import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_colors.dart';
import '../services/kakao_hours_service.dart';
import '../utils/kst.dart';

/// 장소 정보 화면의 '카카오맵 정보' 묶음 (2026-12-10 사용자 "싹 다 넣어").
/// 영업시간(Google에 없을 때만)·평점(Google 리뷰가 없을 때만)·리뷰 장점·시설·좌석·안내·분위기·메뉴·붐비는 때·지하철 출구·홈페이지.
/// 있는 것만 보여 주고, 하나도 없으면 아무것도 그리지 않는다.
/// 아이콘은 다른 화면에서 이미 쓰는 것만 쓴다 (웹은 예전 아이콘 글꼴을 들고 있으면 새 아이콘이 빈칸으로 보였다)
class KakaoPlaceSection extends StatelessWidget {
  final KakaoPlaceHours info;

  /// Google에 영업시간이 없으면 카카오맵 영업시간을 보여 준다
  final bool showHours;

  /// Google 리뷰가 없으면 카카오맵 평점을 보여 준다
  final bool showRating;

  const KakaoPlaceSection({super.key, required this.info, this.showHours = false, this.showRating = false});

  static const _days = '일월화수목금토';

  /// 요일(일=0)별 영업 구간 글 (예: '09:00~19:00'), 쉬는 날은 '휴무'
  static List<String> weekLines(List<(int, int, int?, int?)> periods) {
    String hm(int m) => '${(m ~/ 60 % 24).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
    return [
      for (var d = 0; d < 7; d++)
        () {
          final ranges = [
            for (final (day, open, closeDay, close) in periods)
              if (day == d) close == null || closeDay == null ? '24시간' : '${hm(open)}~${hm(close)}',
          ];
          return ranges.isEmpty ? '휴무' : ranges.join(', ');
        }(),
    ];
  }

  /// 오늘 가장 붐비는 시각 (방문자 수 1등), 모르면 null
  static int? busiestHour(List<List<int>>? visitors, DateTime now) {
    if (visitors == null || visitors.length != 7) return null;
    final day = visitors[now.weekday % 7];
    var best = -1;
    int? hour;
    for (var h = 0; h < day.length; h++) {
      if (day[h] > best) {
        best = day[h];
        hour = h;
      }
    }
    return best > 0 ? hour : null;
  }

  static String _won(int price) {
    final s = price.toString();
    final out = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
      out.write(s[i]);
    }
    return '$out원';
  }

  @override
  Widget build(BuildContext context) {
    final now = Kst.now();
    final rows = <Widget>[];

    if (showHours && info.hoursKnown) {
      final lines = weekLines(info.periods!);
      final today = now.weekday % 7;
      rows.add(_row(
        Icons.schedule,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final d in [1, 2, 3, 4, 5, 6, 0])
              Text(
                '${_days[d]}  ${lines[d]}',
                style: d == today ? AppText.bodyStrong : AppText.body.copyWith(color: AppColors.textSecondary),
              ),
          ],
        ),
      ));
    }
    if (showRating && info.rating != null && info.reviews > 0) {
      rows.add(_row(
        Icons.star_rounded,
        Text('카카오맵 평점 ${info.rating!.toStringAsFixed(1)} · 리뷰 ${info.reviews}개', style: AppText.bodyStrong),
      ));
    }
    final strengths = [for (final (n, c) in info.strengths) if (c > 0) '$n $c'];
    if (strengths.isNotEmpty) {
      rows.add(_row(Icons.thumb_up_alt_outlined, Text('리뷰 장점 · ${strengths.take(4).join(' · ')}', style: AppText.body)));
    }
    final chips = {...info.icons, ...info.seats.map((s) => '$s 좌석')}.toList();
    if (chips.isNotEmpty) {
      rows.add(_row(
        Icons.storefront_outlined,
        Wrap(spacing: 6, runSpacing: 6, children: [for (final c in chips) _chip(c)]),
      ));
    }
    for (final (title, text) in info.notes) {
      rows.add(_row(Icons.info_outline, Text('$title · $text', style: AppText.body)));
    }
    final words = [
      if (info.moods.isNotEmpty) '분위기: ${info.moods.take(3).join(', ')}',
      if (info.purposes.isNotEmpty) '많이 가는 때: ${info.purposes.take(3).join(', ')}',
      if (info.companions.isNotEmpty) '함께 간 사람: ${info.companions.take(3).join(', ')}',
    ];
    if (words.isNotEmpty) {
      rows.add(_row(
        Icons.auto_awesome,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final w in words) Text(w, style: AppText.body)],
        ),
      ));
    }
    final menu = [for (final (name, price) in info.menu) if (price != null) (name, price)].take(5).toList();
    if (menu.isNotEmpty) {
      rows.add(_row(
        Icons.restaurant_menu,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (name, price) in menu)
              Row(
                children: [
                  Expanded(child: Text(name, style: AppText.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 8),
                  Text(_won(price), style: AppText.bodyStrong),
                ],
              ),
          ],
        ),
      ));
    }
    if (busiestHour(info.visitors, now) case final h?) {
      rows.add(_row(
        Icons.group_outlined,
        Text('오늘(${_days[now.weekday % 7]}) 가장 붐비는 때 · $h시쯤', style: AppText.body),
      ));
    }
    if (info.subway case final s?) {
      final exit = s.exit.isEmpty ? '' : ' ${s.exit}번 출구';
      final walk = s.minutes == null ? '' : '에서 걸어서 ${s.minutes}분';
      rows.add(_row(Icons.directions_subway_outlined, Text('${s.station}$exit$walk', style: AppText.body)));
    }
    if (info.homepage.isNotEmpty) {
      rows.add(_row(
        Icons.link_rounded,
        InkWell(
          onTap: () {
            final uri = Uri.tryParse(info.homepage);
            if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
          },
          child: Text(
            info.homepage.replaceFirst(RegExp(r'^https?://(www\.)?'), ''),
            style: AppText.body.copyWith(color: AppColors.primaryText, decoration: TextDecoration.underline),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ));
    }
    if (rows.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('카카오맵 정보', style: AppText.headline),
        const SizedBox(height: 10),
        ...rows,
        const SizedBox(height: 2),
        const Text('출처: 카카오맵', style: AppText.small),
      ],
    );
  }

  Widget _row(IconData icon, Widget child) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon, size: 18, color: AppColors.textTertiary),
            ),
            const SizedBox(width: 10),
            Expanded(child: child),
          ],
        ),
      );

  Widget _chip(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Text(text, style: AppText.caption.copyWith(color: AppColors.textSecondary)),
      );
}
