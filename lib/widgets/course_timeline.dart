import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/google_places_service.dart';
import '../services/place_info_service.dart';
import '../services/tmap_service.dart';

/// 코스 확인 화면과 모임 후보 상세에서 함께 쓰는 코스 타임라인 조각들.
/// - [CourseStopTile]: 장소 한 곳 (번호 · 칸·시간 · 사진 · 이름 · 업종 · 별점 · 추천 이유)
/// - [WalkRow]: 장소 사이 도보 시간 줄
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

  /// 50m 이상 떨어진 구간은 TMAP 도보 경로로 다시 계산한다. 실패한 구간은 추정치 그대로.
  static Future<List<WalkInfo?>> routeAll(
    List<CourseStop> stops,
    List<WalkInfo?> estimates, {
    TmapService? tmap,
  }) {
    final service = tmap ?? TmapService();
    Future<WalkInfo?> route(int i) async {
      final estimate = estimates[i];
      if (estimate == null || estimate.meters < 50) return estimate;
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

  /// 걸어서 도는 코스 기준으로 20분이 넘으면 "조금 멀어요"
  bool get isLong => minutes > 20;

  String get distanceLabel =>
      meters < 1000 ? '${(meters / 10).round() * 10}m' : '${(meters / 1000).toStringAsFixed(1)}km';
}

/// 코스 속 장소 한 곳. 누르면 [onTap] (보통 장소 정보 화면).
/// 사진이 저장돼 있지 않은 장소(모임 후보 등)는 Google에서 사진·별점을 불러온다.
class CourseStopTile extends StatefulWidget {
  final int index;
  final CourseStop stop;
  final VoidCallback onTap;

  const CourseStopTile({
    super.key,
    required this.index,
    required this.stop,
    required this.onTap,
  });

  @override
  State<CourseStopTile> createState() => _CourseStopTileState();
}

class _CourseStopTileState extends State<CourseStopTile> {
  /// 저장된 사진이 없을 때만 조회한다 (같은 장소는 메모리에 있어서 다시 묻지 않는다).
  late final Future<GooglePlace?> _info =
      widget.stop.photoUrl.isEmpty && widget.stop.hasCoordinate
          ? PlaceInfoService().lookupStop(widget.stop)
          : Future.value(null);

  CourseStop get stop => widget.stop;

  /// "업종 · 주소 · 거리" 중 업종의 마지막 칸 (예: "음식점 > 양식 > 이탈리안" → "이탈리안")
  String get _kind {
    final first = stop.info.split(RegExp(r'[·•]')).first.trim();
    return first.split('>').last.trim();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<GooglePlace?>(
      future: _info,
      builder: (context, snapshot) {
        final info = snapshot.data;
        final photoUrl = stop.photoUrl.isNotEmpty
            ? stop.photoUrl
            : info == null
                ? ''
                : PlaceInfoService().photoUrlOf(info);
        final rating = stop.rating ?? info?.rating;
        final ratingCount = stop.rating != null ? stop.ratingCount : info?.userRatingCount ?? 0;
        final showRating = PlaceInfoService.ratingReliable(rating, ratingCount);

        return InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: AppColors.primary,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '${widget.index + 1}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      stop.timeRange.isEmpty ? stop.category : '${stop.category} · ${stop.timeRange}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const Spacer(),
                    const Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.textTertiary),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        width: 64,
                        height: 64,
                        child: photoUrl.isEmpty
                            ? _iconBox()
                            : Image.network(
                                photoUrl,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => _iconBox(),
                              ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            stop.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              if (_kind.isNotEmpty)
                                Flexible(
                                  child: Text(
                                    _kind,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                                  ),
                                ),
                              if (showRating) ...[
                                if (_kind.isNotEmpty) const SizedBox(width: 8),
                                const Icon(Icons.star_rounded, size: 15, color: AppColors.star),
                                const SizedBox(width: 2),
                                Text(
                                  '${rating!.toStringAsFixed(1)} ($ratingCount)',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (stop.reason.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppColors.aiSoft,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.auto_awesome, size: 14, color: AppColors.ai),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            stop.reason,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, height: 1.4, color: AppColors.textPrimary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _iconBox() => Container(
        color: stop.color.withValues(alpha: 0.15),
        alignment: Alignment.center,
        child: Icon(stop.icon, color: stop.color, size: 28),
      );
}

/// 장소 사이 도보 시간 줄
class WalkRow extends StatelessWidget {
  final WalkInfo? walk;
  const WalkRow({super.key, required this.walk});

  @override
  Widget build(BuildContext context) {
    final w = walk;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 0, 6),
      child: Row(
        children: [
          Container(width: 2, height: 22, color: AppColors.divider),
          const SizedBox(width: 12),
          const Icon(Icons.directions_walk_rounded, size: 16, color: AppColors.textSecondary),
          const SizedBox(width: 4),
          Text(
            w == null ? '도보 정보 없음' : '도보 ${w.minutes}분 · ${w.distanceLabel}',
            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
          if (w != null && w.isLong) ...[
            const SizedBox(width: 6),
            const Text(
              '조금 멀어요',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.primary),
            ),
          ],
        ],
      ),
    );
  }
}
