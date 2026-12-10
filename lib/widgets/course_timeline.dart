import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../models/transport.dart';
import '../services/course_api_service.dart';
import '../services/google_places_service.dart';
import '../services/parking_service.dart';
import '../services/place_conditions.dart';
import '../services/place_info_service.dart';
import '../services/reservation_hint.dart';
import '../services/ride_leg_service.dart';
import '../services/tmap_service.dart';
import '../services/travel_time_service.dart';
import 'reservation_sheet.dart';

/// 추천 코스 화면·코스 확인 화면·모임 후보 상세에서 함께 쓰는 코스 타임라인 조각들.
/// 왼쪽 레일(주황 번호 + 연한 주황 점선)이 만나는 곳 → 장소 → 도보 줄을 한 줄로 잇는다.
/// - [CourseStartRow]: 만나는 곳에서 1번 장소까지 (레일 맨 위의 작은 점). 자차 코스는 [CarStartRow] (1번 근처 주차장)
/// - [CourseStopTile]: 장소 한 곳 (번호 / 칸·시간 · 이름 · 업종·별점 · 사진 / 추천 이유)
/// - [WalkRow]: 장소 사이 도보 시간 줄
/// - [RideRow]: 장소 사이 탈것 구간 줄 (굵은 실선 레일, 지하철·버스·택시·차), [CourseMoveChips]: 이동 요약 칩
/// - [WalkInfo]: 도보 거리·시간 (직선거리 추정 → TMAP 경로로 갱신)

/// 두 장소 사이 도보 거리·시간
class WalkInfo {
  final int meters;
  final int minutes;

  const WalkInfo({required this.meters, required this.minutes});

  /// 직선거리 × 1.3, 시속 4km로 추정 (일정 상세와 같은 기준). 좌표가 없으면 null.
  static WalkInfo? estimate(CourseStop a, CourseStop b) {
    if (!a.hasCoordinate || !b.hasCoordinate) return null;
    const earthRadius = 6371000.0;
    double rad(double deg) => deg * math.pi / 180;
    final dLat = rad(b.y! - a.y!);
    final dLng = rad(b.x! - a.x!);
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(a.y!)) * math.cos(rad(b.y!)) * math.pow(math.sin(dLng / 2), 2);
    final meters = (2 * earthRadius * math.asin(math.sqrt(h)) * 1.3).round();
    return WalkInfo(meters: meters, minutes: math.max(1, (meters / (4000 / 60)).ceil()));
  }

  /// 장소 사이마다 추정치 (i번째 → i+1번째)
  static List<WalkInfo?> estimateAll(List<CourseStop> stops) => [
        for (var i = 0; i + 1 < stops.length; i++) estimate(stops[i], stops[i + 1]),
      ];

  /// 이보다 가까운 구간(어림값)은 TMAP을 부르지 않는다. 직선 300m × 1.3
  /// 2026-11-24 버그 점검 M7: 추천 엔진(CourseApiService.shortWalkMeters, 직선 300m)과 같은 기준으로 맞춘다.
  /// (같은 건물처럼 아주 가까운 곳을 TMAP이 다른 길에 붙여 '멀다'고 보여 주지 않게)
  static const double _routeFromMeters = CourseApiService.shortWalkMeters * 1.3;

  /// 직선 300m(어림값 390m) 이상 떨어진 구간만 TMAP 도보 경로로 다시 계산한다. 실패한 구간은 추정치 그대로.
  /// 추천 엔진이 이미 잰 구간은 TmapService가 기억해 두어서 TMAP을 다시 부르지 않는다.
  /// [skip][i]가 true인 구간(탈것 구간, RideLegService.ridesOf)은 걷지 않으니 TMAP을 부르지 않는다.
  static Future<List<WalkInfo?>> routeAll(
    List<CourseStop> stops,
    List<WalkInfo?> estimates, {
    TmapService? tmap,
    List<bool> skip = const [],
  }) {
    final service = tmap ?? TmapService();
    Future<WalkInfo?> route(int i) async {
      final estimate = estimates[i];
      if (i < skip.length && skip[i]) return estimate;
      if (estimate == null || estimate.meters < _routeFromMeters) return estimate;
      final a = stops[i];
      final b = stops[i + 1];
      final result = await service.pedestrianRoute(
        startX: a.x!,
        startY: a.y!,
        endX: b.x!,
        endY: b.y!,
        startName: a.name,
        endName: b.name,
      );
      if (result == null) return estimate;
      return WalkInfo(
        meters: result.distanceMeters,
        minutes: math.max(1, (result.durationSeconds / 60).round()),
      );
    }

    return Future.wait([for (var i = 0; i < estimates.length; i++) route(i)]);
  }

  String get distanceLabel =>
      meters < 1000 ? '${(meters / 10).round() * 10}m' : '${(meters / 1000).toStringAsFixed(1)}km';
}

/// 걷는 시간이 [limit](이 약속에서 고른 걷는 시간, 기본 20분)을 넘을 때 붙이는 주의.
/// 30분도 넘으면 버스·택시, 아니면 조금 멀어요.
String? _walkWarning(int minutes, {int limit = 20}) {
  if (minutes <= limit) return null;
  return minutes > 30 ? '버스나 택시를 추천해요' : '조금 멀어요';
}

// ── 레일 (조각마다 같은 폭·위치를 써야 점선이 한 줄로 이어진다) ──

const double _railWidth = 26;
const double _railGap = 10;
const double _badgeSize = 24;

/// 번호 동그라미 가운데 높이: 카드 첫 줄('식사  18:00 ~ 19:30')과 맞춘다.
const double _badgeCenter = 23;

/// 레일 한 칸: 세로 점선 + (있으면) 표시(번호·점). 표시가 없으면 위아래로 끝까지 잇는다.
/// [solid]면 탈것 구간: 굵은 실선 (시안 v17 '추천 결과 · 대중교통')
class _Rail extends StatelessWidget {
  final bool lineAbove;
  final bool lineBelow;

  /// 표시의 가운데 높이 (칸 맨 위에서부터)
  final double nodeCenter;
  final double nodeSize;
  final Widget? node;
  final bool solid;

  /// 표시 아래를 굵은 실선으로 (만나는 곳 → 탈것 줄, [CourseMeetRow])
  final bool solidBelow;

  const _Rail({
    this.lineAbove = true,
    this.lineBelow = true,
    this.nodeCenter = 0,
    this.nodeSize = 0,
    this.node,
    this.solid = false,
    this.solidBelow = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _railWidth,
      child: CustomPaint(
        painter: _RailPainter(
          lineAbove: lineAbove,
          lineBelow: lineBelow,
          split: node == null ? null : nodeCenter,
          solid: solid,
          solidBelow: solidBelow,
        ),
        child: node == null
            ? null
            : Padding(
                padding: EdgeInsets.only(top: nodeCenter - nodeSize / 2),
                child: Align(alignment: Alignment.topCenter, child: node),
              ),
      ),
    );
  }
}

class _RailPainter extends CustomPainter {
  final bool lineAbove;
  final bool lineBelow;

  /// 점선이 나뉘는 높이 (표시 가운데). null이면 위아래 전체.
  final double? split;

  /// 탈것 구간: 위아래 끝까지 굵은 실선
  final bool solid;

  /// 표시 아래만 굵은 실선 ([CourseMeetRow])
  final bool solidBelow;

  const _RailPainter({
    required this.lineAbove,
    required this.lineBelow,
    this.split,
    this.solid = false,
    this.solidBelow = false,
  });

  static const double _dash = 4;
  static const double _gap = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    if (solid) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = AppColors.primaryLine
          ..strokeWidth = 3,
      );
      return;
    }
    final mid = split ?? size.height / 2;
    final paint = Paint()
      ..color = AppColors.primaryLine
      ..strokeWidth = 1.5;
    if (lineAbove) _dashed(canvas, x, 0, mid, paint);
    if (solidBelow) {
      canvas.drawLine(
        Offset(x, mid),
        Offset(x, size.height),
        Paint()
          ..color = AppColors.primaryLine
          ..strokeWidth = 3,
      );
    } else if (lineBelow) {
      _dashed(canvas, x, mid, size.height, paint);
    }
  }

  void _dashed(Canvas canvas, double x, double from, double to, Paint paint) {
    for (var y = from; y < to; y += _dash + _gap) {
      canvas.drawLine(Offset(x, y), Offset(x, math.min(y + _dash, to)), paint);
    }
  }

  @override
  bool shouldRepaint(_RailPainter old) =>
      old.lineAbove != lineAbove || old.lineBelow != lineBelow || old.split != split || old.solid != solid;
}

class _NumberBadge extends StatelessWidget {
  final int number;
  const _NumberBadge(this.number);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: _badgeSize,
      height: _badgeSize,
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
      child: Text(
        '$number',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w700,
          height: 1,
        ),
      ),
    );
  }
}

/// 만나는 곳에서 1번 장소까지 걷는 시간. 레일 맨 위의 작은 점에서 점선이 시작된다.
class CourseStartRow extends StatelessWidget {
  final int minutes;

  /// 이 시간(분)을 넘으면 "조금 멀어요". 이 약속에서 고른 걷는 시간 (기본 20분)
  final int limit;

  const CourseStartRow({super.key, required this.minutes, this.limit = 20});

  @override
  Widget build(BuildContext context) {
    final warning = _walkWarning(minutes, limit: limit);
    return SizedBox(
      height: 34,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Rail(
            lineAbove: false,
            nodeCenter: 12,
            nodeSize: 8,
            node: SizedBox(
              width: 8,
              height: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(color: AppColors.primaryLine, shape: BoxShape.circle),
              ),
            ),
          ),
          const SizedBox(width: _railGap),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('만나는 곳에서 도보 $minutes분', style: AppText.caption),
                  if (warning != null) ...[
                    const SizedBox(width: 6),
                    Flexible(child: _WarningText(warning)),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 만나는 곳 줄: 다른 동네 가게(1번)까지 탈것으로 가는 코스의 맨 위 (2026-12-09 시안 '④ 추천 코스').
/// '배화여자대학교에서 만나요 · 12:00'. 작은 점 아래로 굵은 실선이 이어져 탈것 줄([RideRow.start])로 간다.
class CourseMeetRow extends StatelessWidget {
  final String place;

  /// 만나는 시각 ('12:00')
  final String time;

  const CourseMeetRow({super.key, required this.place, required this.time});

  @override
  Widget build(BuildContext context) {
    final where = place.trim().isEmpty ? '만나는 곳' : place.trim();
    return SizedBox(
      height: 34,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Rail(
            lineAbove: false,
            solidBelow: true,
            nodeCenter: 12,
            nodeSize: 8,
            node: SizedBox(
              width: 8,
              height: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(color: AppColors.primaryLine, shape: BoxShape.circle),
              ),
            ),
          ),
          const SizedBox(width: _railGap),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                '$where에서 만나요 · $time',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.caption,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 장소 카드의 칸·시간 옆 작은 배지 ([warn]이면 주황)
typedef StopBadge = ({String label, bool warn});

class _StopBadgeChip extends StatelessWidget {
  final StopBadge badge;

  const _StopBadgeChip(this.badge);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: badge.warn ? AppColors.primarySoft : AppColors.surface,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        badge.label,
        style: TextStyle(
          fontSize: 11.5,
          height: 1.35,
          fontWeight: FontWeight.w600,
          color: badge.warn ? AppColors.primaryText : AppColors.textSecondary,
        ),
      ),
    );
  }
}

/// 코스 속 장소 한 곳. 누르면 [onTap] (보통 장소 정보 화면).
/// 사진이 저장돼 있지 않은 장소(모임 후보 등)는 Google에서 사진·별점을 불러온다.
class CourseStopTile extends StatefulWidget {
  final int index;
  final CourseStop stop;
  final VoidCallback onTap;

  /// 코스를 만들 때 확인한 정보 한 줄 (모임 후보: "평점 4.5(120) · 보통 가격 · 최근 3개월 블로그 12개(협찬 제외)").
  /// 비어 있으면 안 보인다. 별점은 위 줄에 따로 있어서 평점 부분은 빼고 보여 준다.
  final String verified;

  /// 번호 위쪽 점선. 기본은 2번째 장소부터 (1번 위에 [CourseStartRow]가 있으면 true로 준다).
  final bool? lineAbove;

  /// 마지막 장소면 번호 아래 점선을 그리지 않는다.
  final bool isLast;

  /// 카드 아래에 붙는 것 (추천 코스 편집 중의 [다시 추천] [직접 찾기] [삭제], 모임 의견 받기의 [이 칸 바꾸기])
  final Widget? footer;

  /// 카드 안 맨 아래에 붙는 것 (모임 코스의 '내 취향 반영' 줄, 바꾸자고 한 요청 상자). 앞에 다른 줄이 없으면 얇은 선 아래에.
  final Widget? cardFooter;

  /// 다른 장소로 바꾸는 중이면 사진 자리에 로딩 표시
  final bool busy;

  /// 칸·시간 옆 작은 배지 (2026-12-08 모임 대기실 가독성 C안: '알레르기 확인'은 주황, '대신 넣은 곳'은 회색).
  /// 자세한 말은 'AI가 이렇게 짠 이유' 창에 있다.
  final List<StopBadge> badges;

  const CourseStopTile({
    super.key,
    required this.index,
    required this.stop,
    required this.onTap,
    this.verified = '',
    this.lineAbove,
    this.isLast = false,
    this.footer,
    this.cardFooter,
    this.busy = false,
    this.badges = const [],
  });

  @override
  State<CourseStopTile> createState() => _CourseStopTileState();
}

class _CourseStopTileState extends State<CourseStopTile> {
  /// 저장된 사진이 없을 때만 조회한다 (같은 장소는 메모리에 있어서 다시 묻지 않는다).
  late Future<GooglePlace?> _info = _lookup();

  CourseStop get stop => widget.stop;

  Future<GooglePlace?> _lookup() => stop.photoUrl.isEmpty && stop.hasCoordinate
      ? PlaceInfoService().lookupStop(stop)
      : Future.value(null);

  @override
  void didUpdateWidget(CourseStopTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 편집에서 이 자리의 장소가 바뀌면 사진·별점을 다시 찾는다.
    if (oldWidget.stop.name != widget.stop.name ||
        oldWidget.stop.photoUrl != widget.stop.photoUrl) {
      _info = _lookup();
    }
  }

  /// "업종 · 주소 · 거리" 중 업종의 마지막 칸 (예: "음식점 > 양식 > 이탈리안" → "이탈리안")
  String get _kind {
    final first = stop.info.split(RegExp(r'[·•]')).first.trim();
    return first.split('>').last.trim();
  }

  /// 확인한 정보에서 별점 줄과 겹치는 "평점 4.5(120)"는 뺀다. 자리 조건 근거는 카드에 보이지 않는다 (2026-12-10).
  String get _checked => PlaceConditions.withoutEvidence(ReservationHint.withoutLabels(widget.verified))
      .split(' · ')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty && !part.startsWith('평점 '))
      .join(' · ');

  /// 2026-12-07 예약 권장 표시 (docs/specs/reservation.md): 코스를 만들 때 블로그 후기로 본 [예약 필수]·[예약 추천]
  ReservationHint? get _reservation =>
      ReservationHint.ofVerified(widget.verified.isNotEmpty ? widget.verified : stop.verified);

  /// "업종 · 주소 · 거리" 중 주소 (네이버 지도에서 같은 이름의 다른 동네 가게를 줄일 때)
  String get _address {
    final parts = stop.info.split(RegExp(r'[·•]'));
    return parts.length >= 2 ? parts[1].trim() : '';
  }

  void _openReservation(ReservationHint hint) => showReservationSheet(
        context,
        hint: hint,
        name: stop.name,
        address: _address,
        placeUrl: stop.placeUrl,
        lat: stop.y,
        lng: stop.x,
      );

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Rail(
            lineAbove: widget.lineAbove ?? widget.index > 0,
            lineBelow: !widget.isLast,
            nodeCenter: _badgeCenter,
            nodeSize: _badgeSize,
            node: _NumberBadge(widget.index + 1),
          ),
          const SizedBox(width: _railGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FutureBuilder<GooglePlace?>(
                  future: _info,
                  builder: (context, snapshot) => _card(snapshot.data),
                ),
                if (widget.footer != null) ...[
                  const SizedBox(height: 8),
                  widget.footer!,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 흰 카드: 왼쪽에 칸·시간 / 이름 / 업종·별점, 오른쪽에 사진. 추천 이유는 얇은 선 아래 회색 한 줄.
  Widget _card(GooglePlace? info) {
    final photoUrl = stop.photoUrl.isNotEmpty
        ? stop.photoUrl
        : info == null
            ? ''
            : PlaceInfoService().photoUrlOf(info);
    final rating = stop.rating ?? info?.rating;
    final ratingCount = stop.rating != null ? stop.ratingCount : info?.userRatingCount ?? 0;
    final showRating = PlaceInfoService.ratingReliable(rating, ratingCount);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        // 흰 바탕 위에서 카드가 살짝 떠 보이게
        boxShadow: AppShadow.card,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _texts(showRating ? rating : null, ratingCount)),
                    const SizedBox(width: 12),
                    _photo(photoUrl),
                  ],
                ),
                if (_reservation case final hint?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: ReservationChip(hint: hint, onTap: () => _openReservation(hint)),
                  ),
                if (stop.reason.isNotEmpty) _reason(),
                // 2026-12-10 후기 일부를 옮긴 자리 조건 근거 줄('단체석 있다는 후기 "…"')은 빼고, 위 한 줄(AI 요약)로 대신한다
                // 코스를 만들 때 확인한 것 (폐업·영업시간을 거른 뒤 남은 곳의 가격대·최근 블로그 글 수)
                if (_checked.isNotEmpty) _checkedLine(),
                if (widget.cardFooter != null) _inCardFooter(widget.cardFooter!),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 식사  18:00 ~ 19:30 / 이름 / 업종 · ★ 4.6 (49). 리뷰가 적으면 별점을 믿기 어려워 업종만.
  Widget _texts(double? rating, int ratingCount) {
    final when = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: stop.category,
            style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary),
          ),
          if (stop.timeRange.isNotEmpty) TextSpan(text: '  ${stop.timeRange}'),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 13,
        height: 1.4,
        fontWeight: FontWeight.w500,
        color: AppColors.textSecondary,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.badges.isEmpty)
          when
        else
          // 좁으면 배지가 다음 줄로 내려간다
          Wrap(
            spacing: 6,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [when, for (final b in widget.badges) _StopBadgeChip(b)],
          ),
        const SizedBox(height: 2),
        Text(
          stop.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppText.title3.copyWith(height: 1.35),
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            if (_kind.isNotEmpty)
              Flexible(
                child: Text(
                  _kind,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption,
                ),
              ),
            if (rating != null) ...[
              if (_kind.isNotEmpty) const Text('  ·  ', style: AppText.caption),
              const Icon(Icons.star_rounded, size: 15, color: AppColors.star),
              const SizedBox(width: 2),
              Text(
                rating.toStringAsFixed(1),
                style: AppText.caption.copyWith(
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(' ($ratingCount)', style: AppText.caption.copyWith(color: AppColors.textTertiary)),
            ],
          ],
        ),
      ],
    );
  }

  Widget _photo(String photoUrl) {
    final Widget child;
    if (widget.busy) {
      child = Container(
        color: AppColors.surface,
        alignment: Alignment.center,
        child: const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
        ),
      );
    } else if (photoUrl.isEmpty) {
      child = _iconBox();
    } else {
      child = Image.network(
        photoUrl,
        headers: GooglePlacesService.imageHeaders(photoUrl),
        fit: BoxFit.cover,
        // 웹: 카카오맵 사진(kakaocdn)은 CORS를 주지 않아서 그때는 <img>로 그린다 (2026-12-10)
        webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
        errorBuilder: (_, __, ___) => _iconBox(),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: SizedBox(width: 76, height: 76, child: child),
    );
  }

  /// AI가 이 장소를 고른 이유: 강조하지 않고 얇은 선 아래 회색 글자로
  Widget _reason() {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 1, thickness: 1, color: AppColors.dividerSoft),
          const SizedBox(height: 9),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(Icons.auto_awesome, size: 14, color: AppColors.ai),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  stop.reason,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 확인한 정보 한 줄 (회색). 추천 이유·자리 조건 근거가 있으면 그 아래에 선 없이, 없으면 얇은 선 아래에.
  Widget _checkedLine() {
    final first = stop.reason.isEmpty;
    return Padding(
      padding: EdgeInsets.only(top: first ? 10 : 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (first) ...[
            const Divider(height: 1, thickness: 1, color: AppColors.dividerSoft),
            const SizedBox(height: 9),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(Icons.verified_outlined, size: 14, color: AppColors.textSecondary),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '확인한 정보 · $_checked',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 카드 안 맨 아래 ([CourseStopTile.cardFooter]). 위에 추천 이유·근거·확인한 정보가 없으면 얇은 선 아래에.
  Widget _inCardFooter(Widget child) {
    final first = stop.reason.isEmpty && _checked.isEmpty;
    return Padding(
      padding: EdgeInsets.only(top: first ? 10 : 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (first) ...[
            const Divider(height: 1, thickness: 1, color: AppColors.dividerSoft),
            const SizedBox(height: 9),
          ],
          child,
        ],
      ),
    );
  }

  Widget _iconBox() => Container(
        color: stop.color.withValues(alpha: 0.15),
        alignment: Alignment.center,
        child: Icon(stop.icon, color: stop.color, size: 28),
      );
}

/// 장소 사이 도보 시간 줄 (레일 점선이 그대로 지나간다)
class WalkRow extends StatelessWidget {
  final WalkInfo? walk;

  /// 이 시간(분)을 넘으면 "조금 멀어요". 이 약속에서 고른 걷는 시간 (혼자 첫 단계·모임 방장, 기본 20분)
  final int limit;

  /// 도보 줄 뒤에 붙는 말 (자차 코스의 첫 도보 줄: '차는 주차장에 두고 걸어요')
  final String note;

  const WalkRow({super.key, required this.walk, this.limit = 20, this.note = ''});

  @override
  Widget build(BuildContext context) {
    final w = walk;
    final warning = w == null ? null : _walkWarning(w.minutes, limit: limit);
    return SizedBox(
      height: 38,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Rail(),
          const SizedBox(width: _railGap),
          Expanded(
            child: Row(
              children: [
                const Icon(Icons.directions_walk_rounded, size: 15, color: AppColors.textTertiary),
                const SizedBox(width: 4),
                Text(
                  w == null ? '도보 정보 없음' : '도보 ${w.minutes}분 · ${w.distanceLabel}',
                  style: AppText.caption,
                ),
                if (warning != null) ...[
                  const SizedBox(width: 6),
                  Flexible(child: _WarningText(warning)),
                ] else if (note.isNotEmpty)
                  Flexible(
                    child: Text(
                      ' · $note',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── 탈것 구간 (2026-12-05 이동 수단, 시안 v17 '추천 결과 · 대중교통·택시·자차', docs/specs/transport_modes.md 8절) ──

/// 탈것 구간 모양: 노선 색·아이콘
class RideStyle {
  RideStyle._();

  /// 지하철 노선 색 (서울 지하철 노선도 색, 2호선은 시안 색). 긴 이름부터 맞춘다 ('인천2호선'이 '2호선'보다 먼저)
  static const List<(String, Color)> subwayColors = [
    ('인천1호선', Color(0xFF7CA8D5)),
    ('인천2호선', Color(0xFFED8B00)),
    ('신분당', Color(0xFFD4003B)),
    ('수인분당', Color(0xFFF5A200)),
    ('분당', Color(0xFFF5A200)),
    ('경의', Color(0xFF77C4A3)),
    ('공항', Color(0xFF0090D2)),
    ('경춘', Color(0xFF0C8E72)),
    ('우이신설', Color(0xFFB0CE18)),
    ('신림', Color(0xFF6789CA)),
    ('GTX', Color(0xFF9A6292)),
    ('김포', Color(0xFFA17800)),
    ('서해', Color(0xFF81A914)),
    ('의정부', Color(0xFFFDA600)),
    ('에버라인', Color(0xFF509F22)),
    // 다른 도시 도시철도 (2026-12-09 전국). 예전에는 '부산 1호선'이 서울 1호선 색이었다
    ('부산1호선', Color(0xFFF06A00)),
    ('부산2호선', Color(0xFF81BF48)),
    ('부산3호선', Color(0xFFBB8C00)),
    ('부산4호선', Color(0xFF217DCB)),
    ('부산김해', Color(0xFF8652A1)),
    ('동해', Color(0xFF0065B3)),
    ('대구1호선', Color(0xFFD93F5C)),
    ('대구2호선', Color(0xFF00AA80)),
    ('대구3호선', Color(0xFFFFB100)),
    ('대전1호선', Color(0xFF007448)),
    ('광주1호선', Color(0xFF009088)),
    ('1호선', Color(0xFF0052A4)),
    ('2호선', Color(0xFF00843D)),
    ('3호선', Color(0xFFEF7C1C)),
    ('4호선', Color(0xFF00A5DE)),
    ('5호선', Color(0xFF996CAC)),
    ('6호선', Color(0xFFCD7C2F)),
    ('7호선', Color(0xFF747F00)),
    ('8호선', Color(0xFFE6186C)),
    ('9호선', Color(0xFFBDB092)),
  ];

  /// 서울 버스 종류 색 (카카오 응답의 버스 종류 이름에 들어 있는 말로 맞춘다)
  static const List<(String, Color)> busColors = [
    ('간선', Color(0xFF3D5BAB)),
    ('지선', Color(0xFF5BB025)),
    ('마을', Color(0xFF5BB025)),
    ('광역', Color(0xFFE60012)),
    ('직행', Color(0xFFE60012)),
    ('순환', Color(0xFFF2B70A)),
    ('공항', Color(0xFF00A0E9)),
  ];

  /// 노선 배지 색. 모르는 노선은 회색
  static Color lineColor(TransitRide ride) {
    final table = ride.isSubway ? subwayColors : busColors;
    // 지하철은 띄어쓰기를 빼고 맞춘다 ('부산 1호선' → '부산1호선')
    final text = ride.isSubway ? ride.line.replaceAll(' ', '') : '${ride.lineType} ${ride.line}';
    for (final (word, color) in table) {
      if (text.contains(word)) return color;
    }
    return AppColors.textSecondary;
  }

  /// 노선 배지 글자색: 밝은 노선 색(9호선·수인분당선 등)에는 검은 글자
  static Color lineTextColor(Color background) =>
      background.computeLuminance() > 0.4 ? AppColors.textPrimary : Colors.white;

  /// 노선 배지 글자 ('수도권 2호선' → '2호선'). 모르면 빈 글자
  static String lineLabel(TransitRide ride) => ride.line.replaceFirst(RegExp(r'^수도권\s*'), '').trim();

  static IconData iconOf(RideLegInfo info) {
    switch (info.mode) {
      case TransportMode.taxi:
        return Icons.local_taxi_outlined;
      case TransportMode.car:
        return Icons.directions_car_outlined;
      case TransportMode.walk:
      case TransportMode.transit:
        return switch (info.kindLabel) {
          '지하철' => Icons.directions_subway_outlined,
          '버스' => Icons.directions_bus_outlined,
          _ => Icons.directions_transit_outlined,
        };
    }
  }
}

/// 노선 배지 (2호선 · 271). 높이 18, 둥근 알약
class TransitLineBadge extends StatelessWidget {
  final TransitRide ride;
  const TransitLineBadge(this.ride, {super.key});

  @override
  Widget build(BuildContext context) {
    final color = RideStyle.lineColor(ride);
    // 글자 폭만큼만 (alignment를 주면 줄 끝까지 늘어나서 '지하철 13분 · 1,550원'이 세 줄로 깨졌다, 12/05 미리보기)
    return Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(9)),
      child: Center(
        widthFactor: 1,
        child: Text(
          RideStyle.lineLabel(ride),
          style: TextStyle(fontSize: 11, height: 1.2, fontWeight: FontWeight.w700, color: RideStyle.lineTextColor(color)),
        ),
      ),
    );
  }
}

/// 주차장 표시 (둥근 네모 안 P). 시안의 주차 아이콘
class ParkingIcon extends StatelessWidget {
  final double size;
  final Color color;
  const ParkingIcon({super.key, this.size = 15, this.color = AppColors.textSecondary});

  @override
  Widget build(BuildContext context) {
    final box = size * 0.78;
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: Container(
          width: box,
          height: box,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: color, width: 1.4),
            borderRadius: BorderRadius.circular(box * 0.28),
          ),
          child: Text(
            'P',
            style: TextStyle(fontSize: box * 0.62, height: 1, fontWeight: FontWeight.w800, color: color),
          ),
        ),
      ),
    );
  }
}

/// 탈것 구간 글줄.
/// - 대중교통·택시: '지하철 13분 [2호선] · 1,550원' / '홍대입구 → 합정 1정거장 · 걸으면 25분이라 지하철로 이어요'
/// - 자차: '주차한 곳까지 도보 6분' / '차로 28분 · 6.4km' / '서울숲 공영주차장에 주차 · 3번까지 도보 2분'
class RideLines extends StatelessWidget {
  final RideLegInfo info;

  /// 도착 장소 번호 (1부터)
  final int toNumber;

  /// 자차의 첫째·셋째 줄 앞 아이콘 (결과 화면 시안에는 있고, 일정 상세 시안에는 없다)
  final bool subIcons;

  /// 만나는 곳 → 다른 동네 가게(1번) 구간이면 둘째 줄을 [RideLegInfo.startReason]으로 (2026-12-09)
  final bool startLeg;

  const RideLines({super.key, required this.info, required this.toNumber, this.subIcons = true, this.startLeg = false});

  static const TextStyle _head = TextStyle(fontSize: 13, height: 1.45, fontWeight: FontWeight.w600, color: AppColors.textPrimary);
  static const TextStyle _sub = TextStyle(fontSize: 12, height: 1.45, color: AppColors.textSecondary);

  /// 같은 노선은 한 번만, 많아도 세 개까지
  List<TransitRide> get _badges {
    final seen = <String>{};
    return [
      for (final r in info.rides)
        if (RideStyle.lineLabel(r).isNotEmpty && seen.add(RideStyle.lineLabel(r))) r,
    ].take(3).toList();
  }

  @override
  Widget build(BuildContext context) {
    final car = info.mode == TransportMode.car;
    final toCar = info.toCarLine;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (car && toCar != null) ...[
          _subLine(toCar, subIcons ? const Icon(Icons.directions_walk_rounded, size: 14, color: AppColors.textTertiary) : null),
          const SizedBox(height: 4),
        ],
        Text.rich(
          TextSpan(
            children: [
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: const EdgeInsets.only(right: 5),
                  child: Icon(RideStyle.iconOf(info), size: 15, color: AppColors.textPrimary),
                ),
              ),
              TextSpan(text: info.headline),
              for (final ride in _badges)
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(padding: const EdgeInsets.only(left: 5), child: TransitLineBadge(ride)),
                ),
              if (!car && info.mode != TransportMode.taxi && info.fareLabel.isNotEmpty) TextSpan(text: ' · ${info.fareLabel}'),
            ],
          ),
          style: _head,
        ),
        if (car) ...[
          const SizedBox(height: 4),
          _subLine(info.parkLine(toNumber), subIcons ? const ParkingIcon(size: 14) : null),
        ] else if ((startLeg ? info.startReason : info.reason).isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(startLeg ? info.startReason : info.reason, style: _sub),
        ],
      ],
    );
  }

  Widget _subLine(String text, Widget? icon) {
    if (icon == null) return Text(text, style: _sub);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.only(top: 2, right: 4), child: icon),
        Flexible(child: Text(text, style: _sub)),
      ],
    );
  }
}

/// 장소 사이 탈것 구간 줄 (굵은 실선 레일). 어림값을 먼저 보여 주고 잰 값([RideLegService.measure])으로 바꾼다.
/// [measure]가 false면 어림값만 (모임 대기실처럼 열 때마다 길 찾기 API를 부르지 않을 화면).
/// [rail]이 false면 레일 없이 글줄만 (다시 가기 화면처럼 레일이 없는 목록).
class RideRow extends StatefulWidget {
  final TransportMode mode;

  /// 출발 장소. [RideRow.start]는 null이고 [fromPoint]에서 출발한다
  final CourseStop? from;

  /// 만나는 곳 좌표 (경도, 위도): 만나는 곳 → 다른 동네 가게(1번) 구간 ([RideRow.start], 2026-12-09)
  final (double, double)? fromPoint;
  final CourseStop to;

  /// 도착 장소 번호 (1부터)
  final int toNumber;

  /// 앞 장소에서 떠나는 시각 (차 막히는 시간대, 택시 심야 할증)
  final DateTime departAt;

  /// 자차: 처음 세운 주차장을 찾을 1번 장소
  final CourseStop? carStart;

  final bool measure;
  final bool rail;
  final RideLegService? service;

  const RideRow({
    super.key,
    required this.mode,
    required this.from,
    required this.to,
    required this.toNumber,
    required this.departAt,
    this.carStart,
    this.measure = true,
    this.rail = true,
    this.service,
  }) : fromPoint = null;

  /// 만나는 곳 → 1번 탈것 줄 (둘째 줄은 [RideLegInfo.startReason]: '배화여중고 → 대림(구로구청) · 갈아타기 2번')
  const RideRow.start({
    super.key,
    required this.mode,
    required (double, double) from,
    required this.to,
    required this.departAt,
    this.measure = true,
    this.service,
  })  : from = null,
        fromPoint = from,
        toNumber = 1,
        carStart = null,
        rail = true;

  @override
  State<RideRow> createState() => _RideRowState();
}

class _RideRowState extends State<RideRow> {
  late RideLegInfo? _info;
  String _key = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(RideRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_keyOf(widget) != _key) _load();
  }

  static String _keyOf(RideRow w) =>
      '${w.mode.name}|${_fromOf(w)}>${w.to.x},${w.to.y}|${w.departAt.toIso8601String()}|${w.carStart?.x},${w.carStart?.y}';

  static (double, double)? _fromOf(RideRow w) {
    final from = w.from;
    return w.fromPoint ?? (from == null ? null : RideLegService.coordOf(from));
  }

  void _load() {
    final key = _key = _keyOf(widget);
    final from = _fromOf(widget);
    final to = RideLegService.coordOf(widget.to);
    if (from == null || to == null) {
      _info = null;
      return;
    }
    final service = widget.service ?? RideLegService();
    _info = service.estimate(mode: widget.mode, from: from, to: to, departAt: widget.departAt);
    if (!widget.measure) return;
    final carStart = widget.carStart;
    service
        .measure(
          mode: widget.mode,
          from: from,
          to: to,
          departAt: widget.departAt,
          carNear: carStart == null ? null : RideLegService.coordOf(carStart),
        )
        .then((info) {
      if (mounted && key == _key) setState(() => _info = info);
    }, onError: (Object e) => debugPrint('탈것 구간 재기 실패: $e'));
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final lines = info == null
        ? const Text('이동 정보 없음', style: AppText.caption)
        : RideLines(info: info, toNumber: widget.toNumber, startLeg: widget.fromPoint != null);
    if (!widget.rail) return Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: lines);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Rail(solid: true),
          const SizedBox(width: _railGap),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Align(alignment: Alignment.centerLeft, child: lines),
            ),
          ),
        ],
      ),
    );
  }
}

/// 자차 코스 맨 위 줄: 1번 장소 근처 주차장 ('익선동 공영주차장에 주차 · 1번까지 도보 3분'). 만나는 곳 줄 대신.
class CarStartRow extends StatefulWidget {
  final CourseStop first;
  final RideLegService? service;

  const CarStartRow({super.key, required this.first, this.service});

  @override
  State<CarStartRow> createState() => _CarStartRowState();
}

class _CarStartRowState extends State<CarStartRow> {
  late Future<ParkingLot?> _lot = _find();

  Future<ParkingLot?> _find() {
    final at = RideLegService.coordOf(widget.first);
    return at == null ? Future.value(null) : (widget.service ?? RideLegService()).startParking(at);
  }

  @override
  void didUpdateWidget(CarStartRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.first.x != widget.first.x || oldWidget.first.y != widget.first.y) _lot = _find();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ParkingLot?>(
      future: _lot,
      builder: (context, snapshot) {
        final lot = snapshot.data;
        final text = snapshot.connectionState != ConnectionState.done
            ? '1번 근처 주차장 찾는 중…'
            : lot == null
                ? '1번 근처 주차장은 가서 찾아야 해요'
                : '${lot.name}에 주차 · 1번까지 도보 ${lot.walkMinutes}분';
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Rail(
                lineAbove: false,
                nodeCenter: 12,
                nodeSize: 8,
                node: SizedBox(
                  width: 8,
                  height: 8,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: AppColors.primaryLine, shape: BoxShape.circle),
                  ),
                ),
              ),
              const SizedBox(width: _railGap),
              Expanded(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 34),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 3, bottom: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(padding: EdgeInsets.only(top: 1, right: 4), child: ParkingIcon()),
                        Flexible(child: Text(text, style: AppText.caption)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 코스 이름 아래 이동 요약 칩: '걷기 13분' · '지하철 1번 · 13분' (자차는 '주차 2번'도). 탈것 구간이 있는 코스에만 둔다.
class CourseMoveChips extends StatefulWidget {
  final TransportMode mode;
  final List<CourseStop> stops;

  /// 구간마다(i → i+1) 탈것 구간인지 ([RideLegService.ridesOf])
  final List<bool> rides;

  /// 장소 사이 도보 정보 (탈것 구간은 쓰지 않는다)
  final List<WalkInfo?> walks;

  /// 만나는 곳에서 1번까지 걷는 분 (자차는 1번 근처 주차장에서 걷는 분을 쓴다)
  final int? startMinutes;

  /// 약속 날짜 (탈것 구간 출발 시각)
  final DateTime? date;
  final RideLegService? service;

  /// 만나는 곳 좌표 (경도, 위도): 만나는 곳 → 1번을 탈것으로 가는 코스 ([RideLegs.startIsRide], 2026-12-09)
  final (double, double)? startFrom;

  /// [startFrom]에서 떠나는 시각 (약속 시작 시각)
  final DateTime? startDepartAt;

  const CourseMoveChips({
    super.key,
    required this.mode,
    required this.stops,
    required this.rides,
    required this.walks,
    this.startMinutes,
    this.date,
    this.service,
    this.startFrom,
    this.startDepartAt,
  });

  @override
  State<CourseMoveChips> createState() => _CourseMoveChipsState();
}

class _CourseMoveChipsState extends State<CourseMoveChips> {
  List<RideLegInfo> _legs = [];
  ParkingLot? _startLot;
  String _key = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CourseMoveChips oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_keyOf() != _key) _load();
  }

  String _keyOf() => [
        widget.mode.name,
        widget.date?.toIso8601String(),
        '${widget.startFrom}@${widget.startDepartAt?.toIso8601String()}',
        for (final s in widget.stops) '${s.x},${s.y},${s.timeRange}',
      ].join('|');

  void _load() {
    final key = _key = _keyOf();
    final service = widget.service ?? RideLegService();
    final stops = widget.stops;
    // 만나는 곳에서 1번까지 타고 가면 차는 1번 근처에 처음 세운다 (그 주차는 탈것 줄의 도착 주차장)
    final startFrom = widget.startFrom;
    final first = stops.isEmpty ? null : RideLegService.coordOf(stops.first);
    final carStart =
        widget.mode == TransportMode.car && stops.isNotEmpty && startFrom == null ? RideLegService.coordOf(stops.first) : null;
    final legs = <(int, (double, double), (double, double), DateTime)>[
      if (startFrom != null && first != null)
        (-1, startFrom, first, widget.startDepartAt ?? RideLegService.departAt(widget.date, '')),
      for (var i = 0; i + 1 < stops.length && i < widget.rides.length; i++)
        if (widget.rides[i] && RideLegService.coordOf(stops[i]) != null && RideLegService.coordOf(stops[i + 1]) != null)
          (
            i,
            RideLegService.coordOf(stops[i])!,
            RideLegService.coordOf(stops[i + 1])!,
            RideLegService.departAt(widget.date, stops[i].timeRange),
          ),
    ];
    _legs = [for (final l in legs) service.estimate(mode: widget.mode, from: l.$2, to: l.$3, departAt: l.$4)];
    Future.wait([
      for (final l in legs)
        service.measure(mode: widget.mode, from: l.$2, to: l.$3, departAt: l.$4, carNear: l.$1 < 0 ? null : carStart),
    ]).then((measured) async {
      final lot = carStart == null ? null : await service.startParking(carStart);
      if (!mounted || key != _key) return;
      setState(() {
        _legs = measured;
        _startLot = lot;
      });
    }, onError: (Object e) => debugPrint('이동 요약 재기 실패: $e'));
  }

  @override
  Widget build(BuildContext context) {
    if (_legs.isEmpty) return const SizedBox.shrink();
    final car = widget.mode == TransportMode.car;
    var walk = car ? (_startLot?.walkMinutes ?? 0) : (widget.startMinutes ?? 0);
    for (var i = 0; i < widget.walks.length; i++) {
      if (i < widget.rides.length && widget.rides[i]) continue;
      walk += widget.walks[i]?.minutes ?? 0;
    }
    for (final leg in _legs) {
      walk += leg.walkToCarMinutes + (leg.carTo?.walkMinutes ?? 0);
    }
    final rideMinutes = _legs.fold<int>(0, (n, l) => n + l.minutes);
    final estimated = _legs.any((l) => l.estimated);
    final kinds = {for (final l in _legs) l.kindLabel};
    final kind = kinds.length == 1 ? kinds.first : '대중교통';
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        if (walk > 0) _MoveChip(icon: const Icon(Icons.directions_walk_rounded, size: 14, color: AppColors.textSecondary), text: '걷기 $walk분'),
        _MoveChip(
          icon: Icon(RideStyle.iconOf(_legs.first), size: 14, color: AppColors.textSecondary),
          text: '$kind ${_legs.length}번 · ${estimated ? '약 ' : ''}$rideMinutes분',
        ),
        if (car) _MoveChip(icon: const ParkingIcon(size: 14), text: '주차 ${_legs.length + (widget.startFrom == null ? 1 : 0)}번'),
      ],
    );
  }
}

class _MoveChip extends StatelessWidget {
  final Widget icon;
  final String text;
  const _MoveChip({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          const SizedBox(width: 4),
          Text(text, style: const TextStyle(fontSize: 13, color: AppColors.textPrimary)),
        ],
      ),
    );
  }
}

class _WarningText extends StatelessWidget {
  final String text;
  const _WarningText(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppText.small.copyWith(fontWeight: FontWeight.w600, color: AppColors.primary),
      );
}
