import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../screens/date_time_screen.dart';
import '../screens/login_required.dart';
import '../services/course_api_service.dart';
import '../services/google_places_service.dart';
import '../services/hot_place_service.dart';
import '../services/verified_place_service.dart';
import 'course_mode_sheet.dart';
import 'hot_places_section.dart' show HotPlaceGoogle;
import 'primary_button.dart';

/// 요즘 뜨는 곳 자세히: '왜 뜨는 곳인가요?' (docs/specs/home_hot_places.md)
/// 글 수 · 주별 그래프 · 확인한 것 · 출처 / [정보가 달라요] [이 장소로 코스 짜기]
Future<void> showHotPlaceSheet(BuildContext context, {required HotArea area, required HotPlace place}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    builder: (_) => _SheetMessenger(child: _HotPlaceSheet(area: area, place: place, hostContext: context)),
  );
}

/// 많이 찾아가는 곳 자세히: 순위 · 출처 / [카카오맵에서 보기] [이 장소로 코스 짜기]
Future<void> showPopularPlaceSheet(BuildContext context, {required HotArea area, required PopularPlace place}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    builder: (_) => _SheetMessenger(child: _PopularPlaceSheet(area: area, place: place, hostContext: context)),
  );
}

/// 시트 안에서 띄운 안내(SnackBar)를 시트 위에 보여 준다.
/// 그냥 띄우면 시트 아래 홈 화면에 떠서 시트에 가려진다.
// 2026-11-24 버그 점검 L16: 시트 크기만 한 투명 Scaffold를 겹쳐 두고, 시트 안 안내는 여기로 보낸다.
// (터치는 IgnorePointer로 아래 시트 내용에 그대로 간다)
class _SheetMessenger extends StatelessWidget {
  final Widget child;

  const _SheetMessenger({required this.child});

  @override
  Widget build(BuildContext context) {
    return ScaffoldMessenger(
      child: Stack(
        children: [
          child,
          const Positioned.fill(
            child: IgnorePointer(
              child: Scaffold(backgroundColor: Colors.transparent),
            ),
          ),
        ],
      ),
    );
  }
}

/// '이 장소로 코스 짜기' (회원 전용): 시트를 닫고 누구와 정할지 고르는 아래 창을 띄운다 (2026-12-03).
/// - 상황에 맞는 코스 추천받기: 이 가게를 1번 장소로 넣고 상황 추천 흐름
/// - 친구들과 함께 코스 만들기: 이 가게를 만날 곳으로 넣고 모임 만들기
/// 만나는 곳은 이 가게 (다른 동네일 수 있어서 홈 기준 위치를 쓰지 않는다). 로그인·가입을 마치면 이어서 시작한다.
Future<void> _startCourseAt(BuildContext sheetContext, BuildContext hostContext, SelectedLocation meeting, StartPlace start) async {
  Navigator.of(sheetContext).pop();

  final mode = await showCourseModeSheet(hostContext, placeName: start.name);
  if (mode == null || !hostContext.mounted) return;
  final group = mode == CourseMode.group;

  final member = await ensureMemberLogin(hostContext, feature: group ? '모임 만들기는' : '코스 만들기는');
  if (!member || !hostContext.mounted) return;

  // 모임: 이 가게를 모임 코스 1번에 꼭 넣고 만나는 곳은 방장이 정한다 (2026-12-10, 탐색과 같다)
  final data = group
      ? (CourseFlowData(mode: FlowMode.friends)..startPlace = start.copyWith(away: true))
      : (CourseFlowData(mode: FlowMode.solo)
        ..meetingLocation = meeting
        ..startPlace = start);
  Navigator.of(hostContext).push(
    MaterialPageRoute(
      // 모임: 날짜·시간 → 장소 → 모임 설정 / 혼자: 날짜·시간 → 장소 → 누구와 → 상황 → 취향 → 피할 요소
      builder: (_) => DateTimeScreen(data: data, stepTotal: group ? 3 : 6),
    ),
  );
}

Future<void> _openUrl(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  final opened = uri != null && url.isNotEmpty && await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('페이지를 열지 못했어요')));
  }
}

/// 시트 맨 위 손잡이
class _Handle extends StatelessWidget {
  const _Handle();

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          width: 36,
          height: 4,
          margin: const EdgeInsets.only(top: 10, bottom: 14),
          decoration: BoxDecoration(color: AppColors.divider, borderRadius: BorderRadius.circular(2)),
        ),
      );
}

class _HotPlaceSheet extends StatefulWidget {
  final HotArea area;
  final HotPlace place;

  /// 시트를 닫은 뒤 코스 만들기 화면을 열 화면
  final BuildContext hostContext;

  const _HotPlaceSheet({required this.area, required this.place, required this.hostContext});

  @override
  State<_HotPlaceSheet> createState() => _HotPlaceSheetState();
}

class _HotPlaceSheetState extends State<_HotPlaceSheet> {
  bool _reporting = false;

  HotPlace get place => widget.place;

  /// '정보가 달라요': 신고를 남긴다. 서버 함수가 2건 모이면 바로 숨기고 팀원이 다시 본다.
  Future<void> _report() async {
    if (_reporting) return;
    final ok = await ensureMemberLogin(context, feature: '정보 신고는');
    if (!ok || !mounted) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    setState(() => _reporting = true);
    try {
      await FirebaseFirestore.instance.collection('hot_place_reports').add({
        'areaCode': widget.area.code,
        'kakaoId': place.kakaoId,
        'uid': uid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('알려 주셔서 고마워요. 팀에서 다시 확인할게요')),
      );
    } catch (e) {
      debugPrint('요즘 뜨는 곳 신고 실패: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('보내지 못했어요. 잠시 뒤 다시 해 주세요')));
      }
    } finally {
      if (mounted) setState(() => _reporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final area = widget.area;
    final walk = HotPlaceService.walkMinutes(CourseApiServiceLocation.selectedLocation, place.lat, place.lng);
    final sub = [
      if (place.category.isNotEmpty) place.category,
      area.short,
      if (walk != null) '도보 $walk분',
    ].join(' · ');
    final rank = area.shown.indexWhere((p) => p.kakaoId == place.kakaoId);

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.9),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _Handle(),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: FutureBuilder<GooglePlace?>(
                  future: HotPlaceGoogle.of(place.kakaoId),
                  builder: (context, snapshot) {
                    final google = snapshot.data;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _header(google, sub),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 6,
                          children: [
                            _Badge(place.isNew ? '새로 생긴 곳' : '요즘 뜨는 곳', strong: true),
                            if (rank >= 0) _Badge('${area.short} ${rank + 1}위'),
                          ],
                        ),
                        const SizedBox(height: 24),
                        const Text('왜 뜨는 곳인가요?', style: AppText.headline),
                        const SizedBox(height: 10),
                        _stats(),
                        if (place.weekly.length >= 4) ...[
                          const SizedBox(height: 12),
                          _WeeklyCard(place: place),
                        ],
                        const SizedBox(height: 24),
                        const Text('이렇게 확인했어요', style: AppText.headline),
                        const SizedBox(height: 4),
                        ..._checks(google, snapshot.connectionState == ConnectionState.done),
                        const SizedBox(height: 8),
                        Text(
                          '${area.baseLabel} · 카카오 블로그 검색 · Google 지도 · ${HotPlaceService.areaAttribution}',
                          style: AppText.small.copyWith(color: AppColors.textSecondary),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  Expanded(
                    child: PrimaryButton(
                      label: '정보가 달라요',
                      outlined: true,
                      onPressed: _reporting ? null : _report,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: PrimaryButton(
                      label: startCourseHereLabel,
                      onPressed: () => _startCourseAt(context, widget.hostContext, place.location, place.toStartPlace()),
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

  Widget _header(GooglePlace? google, String sub) {
    final photo = HotPlaceGoogle.photoUrl(google, maxWidth: 200);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.md + 2),
          child: SizedBox(
            width: 56,
            height: 56,
            child: photo == null
                ? Container(
                    color: AppColors.primarySoft,
                    child: Icon(
                      place.group == '카페' ? Icons.local_cafe_outlined : Icons.restaurant_outlined,
                      color: AppColors.primary,
                    ),
                  )
                : Image.network(photo,
                    fit: BoxFit.cover,
                    // 웹: 카카오 사진 서버는 CORS가 없어 <img>로 그린다 (2026-12-10)
                    webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                    headers: GooglePlacesService.imageHeaders(photo),
                    errorBuilder: (_, __, ___) => Container(color: AppColors.surface)),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(place.name, style: AppText.title2),
              const SizedBox(height: 2),
              Text(sub, style: AppText.caption),
            ],
          ),
        ),
      ],
    );
  }

  Widget _stats() {
    final usual = place.usual;
    final usualText = usual >= 10 || usual == usual.roundToDouble() ? '${usual.round()}개' : '${usual.toStringAsFixed(1)}개';
    return Row(
      children: [
        Expanded(child: _StatBox(label: '최근 4주 블로그 글', value: '${place.recent}개')),
        const SizedBox(width: 8),
        Expanded(
          child: _StatBox(
            label: '평소 (그 전 8주의 4주 평균)',
            value: usualText,
            trailing: place.ratio == null ? null : '→ ${place.ratio!.toStringAsFixed(1)}배',
          ),
        ),
      ],
    );
  }

  // 2026-11-24 버그 점검 L20: 팀원 확인(approved)으로 통과한 곳은 기준을 넘은 경우가 많은데도
  // '한 주에 몰리지 않았어요'·'구글 확인은 서버가 했어요'처럼 사실과 반대인 줄이 나왔다.
  // 줄마다 실제 값(서버가 남긴 reasons 포함)을 보고, 기준을 넘은 줄은 느낌표 아이콘과 그에 맞는 문구를 쓴다.
  List<Widget> _checks(GooglePlace? google, bool googleDone) {
    String percent(double v) => '${(v * 100).round()}%';
    final approved = place.review == 'approved';
    final teamChecked = approved ? '팀원이 직접 확인했어요' : '팀원이 확인해요';
    final sponsored = place.sponsoredShare;
    final rows = <Widget>[
      _CheckRow(
        title: '이 가게 이야기예요',
        detail: '센 글의 ${percent(place.strictShare)}에 동네 이름이 함께 나와요',
      ),
      if (sponsored != null && place.manySponsored)
        _CheckRow(
          title: '협찬 문구가 있는 글이 약 ${percent(sponsored)}예요',
          detail: "본문에서 '제공받아' 같은 말을 찾은 것 · 30%가 넘어서 $teamChecked",
          ok: false,
        )
      else if (sponsored != null)
        _CheckRow(
          title: '협찬 문구가 있는 글은 약 ${percent(sponsored)}예요',
          detail: "본문에서 '제공받아' 같은 말을 찾은 것 · 그림 배너는 못 잡아요 (30%가 넘으면 팀원이 확인)",
        )
      else if (place.reasons.contains('협찬 확인 전'))
        const _CheckRow(title: '협찬 문구는 확인하지 못했어요', detail: '본문을 읽지 못해서 협찬 글이 섞였을 수 있어요', ok: null),
      if (place.bursty)
        _CheckRow(
          title: '최근 한 주에 글이 몰렸어요',
          detail: '가장 많은 7일이 최근 4주 글의 ${percent(place.burst)} · 60%가 넘어서 $teamChecked',
          ok: false,
        )
      else
        _CheckRow(
          title: '한 주에 몰리지 않았어요',
          detail: '가장 많은 7일이 최근 4주 글의 ${percent(place.burst)} (60%가 넘으면 팀원이 확인)',
        ),
      _CheckRow(
        title: '큰 프랜차이즈가 아니에요',
        detail: '같은 이름 매장 전국 ${place.branches}곳 (30곳 이상이면 빼요)',
      ),
    ];
    if (place.googlePlaceId == null) {
      // 서버가 구글에서 찾지 못했거나(구글에 없어요) 아직 확인하지 않은 곳(구글 확인 전)
      rows.add(_CheckRow(
        title: place.reasons.contains('구글 확인 전') ? '구글에서는 아직 확인하지 않았어요' : '구글 지도에서 찾지 못했어요',
        detail: approved ? '구글 대신 팀원이 블로그 글을 직접 열어 확인했어요' : '구글 리뷰로는 확인하지 못했어요',
        ok: false,
      ));
    } else if (google != null) {
      final rating = google.rating;
      final open = google.businessStatus.isEmpty || google.businessStatus == 'OPERATIONAL';
      final details = [
        '카카오맵 리뷰 ${google.userRatingCount}개',
        if (rating != null && google.userRatingCount >= 5) '★${rating.toStringAsFixed(1)}',
        open ? '영업 중' : '영업 상태 확인 필요',
      ];
      // 서버 자동 통과 기준: 구글 리뷰 30개 이상이고 최근 4주 블로그 글보다 많아야 한다.
      final fewReviews = google.userRatingCount < HotPlace.minGoogleReviews || place.recent >= google.userRatingCount;
      rows.add(fewReviews
          ? _CheckRow(
              title: '구글 리뷰가 아직 적어요',
              detail: [...details, teamChecked].join(' · '),
              ok: false,
            )
          : _CheckRow(title: '구글에서도 확인돼요', detail: details.join(' · '), ok: open));
    } else if (googleDone) {
      rows.add(_CheckRow(
        title: '구글 정보를 불러오지 못했어요',
        detail: place.reasons.contains('구글 리뷰가 적어요')
            ? '서버가 집계할 때 구글 리뷰가 적어서 $teamChecked'
            : '구글 확인은 서버가 집계할 때 했어요',
        ok: null,
      ));
    }
    if (approved) {
      rows.add(_CheckRow(
        title: '팀원이 한 번 더 확인했어요',
        detail: place.googlePlaceId == null ? '블로그 글을 직접 열어 봤어요' : '블로그 글과 구글 리뷰를 직접 열어 봤어요',
      ));
    }
    return rows;
  }
}

class _Badge extends StatelessWidget {
  final String label;
  final bool strong;

  const _Badge(this.label, {this.strong = false});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: strong ? AppColors.primarySoft : AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
            color: strong ? AppColors.primaryDark : AppColors.textSecondary,
          ),
        ),
      );
}

class _StatBox extends StatelessWidget {
  final String label;
  final String value;
  final String? trailing;

  const _StatBox({required this.label, required this.value, this.trailing});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(AppRadius.lg)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, maxLines: 2, style: AppText.small.copyWith(color: AppColors.textSecondary)),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(value, style: AppText.title2),
                if (trailing != null) ...[
                  const SizedBox(width: 6),
                  Text(trailing!, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.primaryDark)),
                ],
              ],
            ),
          ],
        ),
      );
}

/// 확인한 것 한 줄. [ok]: true면 초록 체크, null이면 회색 점선 동그라미
class _CheckRow extends StatelessWidget {
  final String title;
  final String detail;
  final bool? ok;

  const _CheckRow({required this.title, required this.detail, this.ok = true});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 22,
              height: 22,
              margin: const EdgeInsets.only(top: 1),
              decoration: BoxDecoration(
                color: ok == true ? AppColors.successSoft : AppColors.surface,
                shape: BoxShape.circle,
              ),
              child: Icon(
                ok == true ? Icons.check_rounded : (ok == false ? Icons.priority_high_rounded : Icons.remove_rounded),
                size: 14,
                color: ok == true ? AppColors.success : AppColors.textSecondary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.bodyStrong.copyWith(fontSize: 14)),
                  Text(detail, style: AppText.caption),
                ],
              ),
            ),
          ],
        ),
      );
}

/// 주별 블로그 글 수 (12주). 최근 4주는 주황, 점선은 평소 한 주 평균.
class _WeeklyCard extends StatelessWidget {
  final HotPlace place;

  const _WeeklyCard({required this.place});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.divider),
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('주별 블로그 글 수 (협찬 표시 글 제외)', style: AppText.small.copyWith(color: AppColors.textSecondary)),
                ),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(2)),
                ),
                const SizedBox(width: 4),
                Text('최근 4주', style: AppText.small.copyWith(color: AppColors.textSecondary)),
              ],
            ),
            const SizedBox(height: 10),
            Semantics(
              label: '주별 글 수 ${place.weekly.join(', ')}',
              child: SizedBox(
                height: 118,
                width: double.infinity,
                child: CustomPaint(painter: _WeeklyPainter(place.weekly, usualPerWeek: place.prior / 8)),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('${place.weekly.length}주 전', style: AppText.small.copyWith(color: AppColors.textSecondary)),
                Text('이번 주', style: AppText.small.copyWith(color: AppColors.textSecondary)),
              ],
            ),
          ],
        ),
      );
}

class _WeeklyPainter extends CustomPainter {
  final List<int> weekly;
  final double usualPerWeek;

  _WeeklyPainter(this.weekly, {required this.usualPerWeek});

  @override
  void paint(Canvas canvas, Size size) {
    if (weekly.isEmpty) return;
    const top = 16.0; // 숫자 자리
    final chartHeight = size.height - top;
    final maxValue = weekly.fold<int>(1, (m, v) => v > m ? v : m).toDouble();
    const gap = 6.0;
    final barWidth = (size.width - gap * (weekly.length - 1)) / weekly.length;
    final grey = Paint()..color = const Color(0xFFD1D6DB);
    final orange = Paint()..color = AppColors.primary;

    for (var i = 0; i < weekly.length; i++) {
      final recent = i >= weekly.length - 4;
      final h = weekly[i] / maxValue * chartHeight;
      final left = i * (barWidth + gap);
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(left, size.height - h, barWidth, h),
        topLeft: const Radius.circular(4),
        topRight: const Radius.circular(4),
      );
      canvas.drawRRect(rect, recent ? orange : grey);
      if (recent && weekly[i] > 0) {
        final tp = TextPainter(
          text: TextSpan(
            text: '${weekly[i]}',
            // CustomPaint 글자는 테마 글꼴을 물려받지 못해서 앱 글꼴(pubspec.yaml의 family)을 직접 넣는다.
            style: const TextStyle(
              fontFamily: 'Pretendard',
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.primaryDark,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(left + (barWidth - tp.width) / 2, size.height - h - tp.height - 2));
      }
    }

    // 평소 한 주 평균 (점선)
    final y = size.height - (usualPerWeek / maxValue * chartHeight);
    final dash = Paint()
      ..color = const Color(0xFF8B95A1)
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 6) {
      canvas.drawLine(Offset(x, y), Offset((x + 3).clamp(0, size.width), y), dash);
    }
    // 바닥선
    canvas.drawLine(
      Offset(0, size.height),
      Offset(size.width, size.height),
      Paint()
        ..color = AppColors.divider
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _WeeklyPainter old) => old.weekly != weekly || old.usualPerWeek != usualPerWeek;
}

class _PopularPlaceSheet extends StatelessWidget {
  final HotArea area;
  final PopularPlace place;
  final BuildContext hostContext;

  const _PopularPlaceSheet({required this.area, required this.place, required this.hostContext});

  @override
  Widget build(BuildContext context) {
    final walk = HotPlaceService.walkMinutes(CourseApiServiceLocation.selectedLocation, place.lat, place.lng);
    final sub = [
      if (place.category.isNotEmpty) place.category,
      area.short,
      if (walk != null) '도보 $walk분',
    ].join(' · ');
    final month = area.popularMonthLabel;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Handle(),
            Text(place.name, style: AppText.title2),
            const SizedBox(height: 2),
            Text(sub, style: AppText.caption),
            const SizedBox(height: 12),
            Wrap(spacing: 6, children: [
              const _Badge('많이 찾아가는 곳', strong: true),
              if (place.rankLabel.isNotEmpty) _Badge('${area.gu} ${place.rankLabel}'),
            ]),
            const SizedBox(height: 16),
            Text(
              '${month.isNotEmpty ? '$month 한 달 동안 ' : ''}T맵에서 이 식당을 목적지로 검색하고 실제로 운전해 간 횟수로 매긴 '
              '${area.gu} 순위예요. 블로그 글처럼 광고로 부풀릴 수 없어요. 차로 가는 곳 기준이라 걸어서 가는 골목 가게는 덜 잡혀요.',
              style: AppText.body.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 10),
            Text(HotPlaceService.popularAttribution, style: AppText.small.copyWith(color: AppColors.textSecondary)),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: PrimaryButton(
                    label: '카카오맵에서 보기',
                    outlined: true,
                    onPressed: place.placeUrl.isEmpty ? null : () => _openUrl(context, place.placeUrl),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: PrimaryButton(
                    label: startCourseHereLabel,
                    onPressed: () => _startCourseAt(context, hostContext, place.location, place.toStartPlace(area.gu)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 검증된 동네 맛집 자세히 (시안 캔버스 V4): '왜 검증된 곳인가요?'(순위) · 체인 아님 · 출처
/// / [카카오맵에서 보기] [이 장소로 코스 짜기]
Future<void> showVerifiedPlaceSheet(BuildContext context, {required NearbyVerified item, required VerifiedPlaceData data}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    builder: (_) => _SheetMessenger(child: _VerifiedPlaceSheet(item: item, data: data, hostContext: context)),
  );
}

class _VerifiedPlaceSheet extends StatelessWidget {
  final NearbyVerified item;
  final VerifiedPlaceData data;
  final BuildContext hostContext;

  const _VerifiedPlaceSheet({required this.item, required this.data, required this.hostContext});

  @override
  Widget build(BuildContext context) {
    final item = this.item;
    final place = item.place;
    // 홈 구 순위에서 연 가게는 걸어가기 먼 곳도 있어서 거리로 ('2.3km', RankedVerified.distanceLabel)
    final distance = item is RankedVerified ? item.distanceLabel : '도보 ${item.walkMinutes}분';
    final sub = [place.categoryLabel, if (place.gu.isNotEmpty) place.gu, distance].join(' · ');
    final ranks = place.topRanks();
    final month = data.monthLabel;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Handle(),
            Text(place.name, style: AppText.title2),
            const SizedBox(height: 2),
            Text(sub, style: AppText.caption),
            const SizedBox(height: 20),
            const Text('왜 검증된 곳인가요?', style: AppText.headline),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < ranks.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: _RankTile(rank: ranks[i])),
                ],
                if (ranks.length == 1) ...[const SizedBox(width: 8), const Spacer()],
              ],
            ),
            const SizedBox(height: 10),
            Text(
              '${month.isNotEmpty ? '$month 한 달 동안 ' : ''}T맵에서 이 가게를 목적지로 검색하고 실제로 찾아간 횟수로 매긴 순위예요. '
              '광고로 부풀릴 수 없어요. 차로 가는 곳 기준이라 주차하기 쉬운 큰 가게가 더 잘 잡혀요.',
              style: AppText.caption,
            ),
            const SizedBox(height: 12),
            // 2026-12-08: 프랜차이즈도 순위에 넣었다. 프랜차이즈면 알리기만 한다 (회색, 좋고 나쁨 표시 없이)
            place.isChain
                ? const Row(
                    children: [
                      Icon(Icons.storefront_outlined, size: 18, color: AppColors.textSecondary),
                      SizedBox(width: 6),
                      Text('프랜차이즈 가게예요', style: AppText.body),
                    ],
                  )
                : const Row(
                    children: [
                      Icon(Icons.check_rounded, size: 18, color: AppColors.success),
                      SizedBox(width: 6),
                      Text('체인점이 아니에요', style: AppText.body),
                    ],
                  ),
            const SizedBox(height: 14),
            Text(
              '${VerifiedPlaceService.attribution} · ${data.fullMonthLabel} 기준',
              style: AppText.small.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            // 시안 V4처럼 코스 만들기를 넓게, 지도는 아래 글자 버튼으로 (나란히 두면 '카카오맵에서 보기'가 두 줄로 깨진다)
            SizedBox(
              width: double.infinity,
              child: PrimaryButton(
                label: startCourseHereLabel,
                onPressed: () => _startCourseAt(context, hostContext, place.location, place.toStartPlace()),
              ),
            ),
            if (place.placeUrl.isNotEmpty)
              Center(
                child: TextButton(
                  onPressed: () => _openUrl(context, place.placeUrl),
                  style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
                  child: const Text(
                    '카카오맵에서 보기',
                    style: TextStyle(fontFamily: AppText.fontFamily, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 순위 칸: 크게 'N위', 아래에 '마포구 현지인'
class _RankTile extends StatelessWidget {
  final VerifiedRank rank;

  const _RankTile({required this.rank});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.primarySoftBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${rank.rank}위', style: AppText.title2.copyWith(color: AppColors.primaryText)),
          const SizedBox(height: 2),
          Text(rank.scope, style: AppText.caption.copyWith(color: AppColors.textPrimary)),
        ],
      ),
    );
  }
}
