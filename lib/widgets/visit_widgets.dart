import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/visit.dart';
import '../services/course_api_service.dart';
import '../services/firestore_service.dart';
import '../services/visit_service.dart';

/// 다녀온 코스 기억하기 화면 조각 (2026-12-03 시안 1·2·4·5번):
/// - [VisitAskCard]: 홈 '어제 다녀온 코스' 카드 (좋았어요 / 아쉬웠어요 / 안 갔어요)
/// - [ReuseSuggestionCard]: 다가오는 일정이 없을 때 좋았던 코스로 다시 가기
/// - [showVisitPlacesSheet]: 장소마다 남기기
/// - [VisitPlaceNote]: 일정 상세의 장소마다 남긴 후기 한 줄

/// 성공·도착 글자 (흰 바탕에서 4.5:1을 넘기려고 AppColors.success보다 진하게)
const Color visitSuccessText = Color(0xFF0B7A68);

/// 칸 종류 아이콘 상자 (식사·카페·활동·술집 색)
class VisitCategoryTile extends StatelessWidget {
  final String category;
  final double size;

  const VisitCategoryTile({super.key, required this.category, this.size = 44});

  @override
  Widget build(BuildContext context) {
    final kind = CourseApiService.stopKinds[category];
    final color = kind?.$3 ?? AppColors.textSecondary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Icon(kind?.$2 ?? Icons.place_rounded, size: size * 0.5, color: color),
    );
  }
}

/// 주황 동그라미 번호 (코스 안 순서)
class VisitNumberBadge extends StatelessWidget {
  final int number;
  final double size;

  const VisitNumberBadge({super.key, required this.number, this.size = 22});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
      child: Text(
        '$number',
        style: TextStyle(fontSize: size * 0.55, fontWeight: FontWeight.w700, color: Colors.white),
      ),
    );
  }
}

/// 작은 '좋았어요' 배지
class VisitLikedBadge extends StatelessWidget {
  const VisitLikedBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.thumb_up_alt_rounded, size: 13, color: AppColors.primaryText),
          SizedBox(width: 4),
          Text('좋았어요', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.primaryText)),
        ],
      ),
    );
  }
}

/// 홈 '어제 다녀온 코스' 카드 (시안 1번). 구역 제목('어제 다녀온 코스')은 홈이 붙인다.
/// 답하기 전: [좋았어요] [아쉬웠어요] [안 갔어요]. 좋았어요·안 갔어요는 그 자리에서 답한 모습으로 바뀌고 [되돌리기]가 붙는다.
/// 아쉬웠어요는 장소마다 묻는 창을 연다 (홈이 처리한다).
class VisitAskCard extends StatelessWidget {
  final SavedScheduleRecord record;

  /// 지금 답 (이번 실행에서 누른 답을 먼저). null이면 아직 안 남김
  final CourseVerdict? verdict;

  /// 일정 날짜에서 며칠 지났는지 (1 = 어제)
  final int daysAgo;

  /// 위쪽(코스 제목)을 누르면 일정 상세
  final VoidCallback onOpen;
  final ValueChanged<CourseVerdict> onAnswer;

  /// 장소별로 남기기·고치기
  final VoidCallback onPlaces;
  final VoidCallback onUndo;

  const VisitAskCard({
    super.key,
    required this.record,
    required this.verdict,
    required this.daysAgo,
    required this.onOpen,
    required this.onAnswer,
    required this.onPlaces,
    required this.onUndo,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onOpen,
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(AppRadius.md + 2),
                  ),
                  child: const Icon(Icons.route_rounded, size: 22, color: AppColors.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(record.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.headline),
                      Text(
                        '${VisitRules.daysAgoLabel(daysAgo)} · ${VisitRules.dateLabel(record.date)} · 장소 ${record.stops.length}곳',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          verdict == null ? _buildQuestion() : _buildAnswered(verdict!),
        ],
      ),
    );
  }

  Widget _buildQuestion() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '다녀온 코스는 어땠어요?',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _AnswerButton(
                icon: Icons.thumb_up_alt_outlined,
                label: CourseVerdict.liked.label,
                onTap: () => onAnswer(CourseVerdict.liked),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _AnswerButton(
                icon: Icons.thumb_down_alt_outlined,
                label: CourseVerdict.disliked.label,
                onTap: () => onAnswer(CourseVerdict.disliked),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _AnswerButton(
                label: CourseVerdict.skipped.label,
                color: AppColors.textSecondary,
                onTap: () => onAnswer(CourseVerdict.skipped),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAnswered(CourseVerdict verdict) {
    const buttonText = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);
    final undo = TextButton(
      onPressed: onUndo,
      style: TextButton.styleFrom(
        foregroundColor: AppColors.textSecondary,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        minimumSize: const Size(0, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
      ),
      child: const Text('되돌리기', style: buttonText),
    );
    if (verdict == CourseVerdict.skipped) {
      return Row(
        children: [
          const Expanded(
            child: Text(
              '알겠어요. 이 코스는 기록하지 않을게요',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
            ),
          ),
          undo,
        ],
      );
    }
    final liked = verdict == CourseVerdict.liked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(Icons.check_circle_rounded, size: 20, color: visitSuccessText),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    liked ? '좋았던 코스로 모아 둘게요' : '아쉬웠던 곳은 다음 코스에 넣지 않을게요',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    liked ? '다시 가고 싶을 때 홈과 일정 탭에서 바로 꺼내 쓸 수 있어요' : '마이 › 다녀온 곳에서 언제든 바꿀 수 있어요',
                    style: AppText.caption,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 44,
                child: TextButton(
                  onPressed: onPlaces,
                  style: TextButton.styleFrom(
                    backgroundColor: AppColors.surface,
                    foregroundColor: AppColors.textPrimary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
                  ),
                  child: Text(liked ? '장소별로 남기기' : '장소별로 고치기', style: buttonText),
                ),
              ),
            ),
            const SizedBox(width: 8),
            undo,
          ],
        ),
      ],
    );
  }
}

class _AnswerButton extends StatelessWidget {
  final IconData? icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _AnswerButton({
    this.icon,
    required this.label,
    this.color = AppColors.textPrimary,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadius.md);
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: radius, side: const BorderSide(color: AppColors.divider)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 46,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 17, color: color),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// 다가오는 일정이 없을 때: 좋았던 코스로 다시 가기 (시안 5번)
class ReuseSuggestionCard extends StatelessWidget {
  final SavedScheduleRecord record;
  final VoidCallback onReuse;

  /// 더 보기 (마이 › 다녀온 곳)
  final VoidCallback onMore;

  const ReuseSuggestionCard({
    super.key,
    required this.record,
    required this.onReuse,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final who = VisitRules.withWhomLabel(record.reviewContext.withWhom);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppRadius.md + 2),
                ),
                child: const Icon(Icons.event_available_rounded, size: 24, color: AppColors.textTertiary),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('예정된 일정이 없어요', style: AppText.headline),
                    Text('좋았던 코스로 다시 가 볼까요?', style: AppText.caption),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: AppColors.surfaceSubtle,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: AppColors.dividerSoft),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const VisitLikedBadge(),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        [VisitRules.shortDate(record.date), if (who.isNotEmpty) who].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  record.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.headline.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  VisitRules.route(record.stops.map((s) => s.name)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: FilledButton.icon(
                          onPressed: onReuse,
                          icon: const Icon(Icons.replay_rounded, size: 18),
                          label: const Text('이 코스로 다시 가기'),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.primarySoft,
                            foregroundColor: AppColors.primaryText,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
                            textStyle: const TextStyle(
                              fontFamily: AppText.fontFamily,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    TextButton(
                      onPressed: onMore,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.textSecondary,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 44),
                      ),
                      child: const Text('더 보기', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 장소마다 남기기 (시안 2번). 고른 후기를 돌려준다 (고르지 않은 곳은 빠진다). 닫으면 null.
/// [heading]: 맨 위 작은 줄 (예: "어제 · 연남동에서 보내는 토요일 저녁")
/// [visit]: 지금까지 남긴 후기 (코스 전체를 좋았다고 했으면 장소마다 좋았어요로 미리 골라 둔다)
Future<Map<String, PlaceVerdict>?> showVisitPlacesSheet(
  BuildContext context, {
  required String heading,
  required List<VisitStop> stops,
  required VisitRecord visit,
}) {
  return showModalBottomSheet<Map<String, PlaceVerdict>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    builder: (_) => _VisitPlacesSheet(heading: heading, stops: stops, visit: visit),
  );
}

class _VisitPlacesSheet extends StatefulWidget {
  final String heading;
  final List<VisitStop> stops;
  final VisitRecord visit;

  const _VisitPlacesSheet({required this.heading, required this.stops, required this.visit});

  @override
  State<_VisitPlacesSheet> createState() => _VisitPlacesSheetState();
}

class _VisitPlacesSheetState extends State<_VisitPlacesSheet> {
  late final Map<String, PlaceVerdict> _picks = {
    for (final stop in widget.stops)
      if (widget.visit.placeVerdict(stop.key) != null) stop.key: widget.visit.placeVerdict(stop.key)!,
  };

  void _pick(String key, PlaceVerdict verdict) {
    setState(() {
      if (_picks[key] == verdict) {
        _picks.remove(key);
      } else {
        _picks[key] = verdict;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.heading,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primaryText),
                  ),
                  const SizedBox(height: 4),
                  const Text('장소마다 어땠어요?', style: AppText.title2),
                  const SizedBox(height: 6),
                  const Text(
                    '아쉬웠던 곳은 다음 코스에 넣지 않아요. 고르지 않은 곳은 그대로 둬요.',
                    style: TextStyle(fontSize: 14, height: 1.45, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                itemCount: widget.stops.length,
                separatorBuilder: (_, __) => const Divider(height: 28, color: AppColors.dividerSoft),
                itemBuilder: (context, i) => _buildStop(i),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.divider, width: 0.5)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.info_outline_rounded, size: 16, color: AppColors.textSecondary),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '고른 내용은 마이 › 다녀온 곳에서 언제든 바꿀 수 있어요',
                          style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 52,
                    child: FilledButton(
                      onPressed: _picks.isEmpty ? null : () => Navigator.of(context).pop(Map.of(_picks)),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: AppColors.surface,
                        disabledForegroundColor: AppColors.textTertiary,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                        textStyle: AppText.headline,
                      ),
                      child: const Text('저장하기'),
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

  Widget _buildStop(int i) {
    final stop = widget.stops[i];
    final arrival = widget.visit.arrivals[stop.key];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            VisitNumberBadge(number: i + 1),
            const SizedBox(width: 10),
            VisitCategoryTile(category: stop.category),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    stop.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                  Text(
                    '${stop.category} · ${stop.timeRange.replaceAll('~', '–')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption,
                  ),
                  if (arrival != null)
                    Row(
                      children: [
                        const Icon(Icons.where_to_vote_rounded, size: 14, color: visitSuccessText),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            '길찾기로 도착했어요 · ${VisitRules.clock(arrival)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: visitSuccessText),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            for (final verdict in PlaceVerdict.values) ...[
              if (verdict != PlaceVerdict.values.first) const SizedBox(width: 6),
              Expanded(
                child: _VerdictChip(
                  label: verdict.label,
                  selected: _picks[stop.key] == verdict,
                  onTap: () => _pick(stop.key, verdict),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _VerdictChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _VerdictChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadius.md);
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? AppColors.primarySoft : Colors.white,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Container(
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                color: selected ? AppColors.primary : AppColors.divider,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (selected) ...[
                  const Icon(Icons.check_rounded, size: 16, color: AppColors.primaryText),
                  const SizedBox(width: 3),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? AppColors.primaryText : AppColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 일정 상세의 장소 아래 한 줄: 남긴 후기 배지 + 길찾기 도착 시각 (시안 4번)
class VisitPlaceNote extends StatelessWidget {
  final PlaceVerdict? verdict;
  final DateTime? arrival;

  /// 아직 다시 안 넣는 곳인지. 마이 › 다녀온 곳에서 [다시 넣기]를 했으면 false ('다음엔 빼요'를 붙이지 않는다)
  final bool skipped;

  const VisitPlaceNote({super.key, required this.verdict, this.arrival, this.skipped = true});

  @override
  Widget build(BuildContext context) {
    final badge = switch (verdict) {
      PlaceVerdict.good => _badge(Icons.thumb_up_alt_rounded, '좋았어요', AppColors.primarySoft, AppColors.primaryText),
      PlaceVerdict.bad => _badge(Icons.thumb_down_alt_rounded, skipped ? '아쉬웠어요 · 다음엔 빼요' : '아쉬웠어요',
          AppColors.surface, AppColors.textSecondary),
      PlaceVerdict.notVisited =>
        _badge(Icons.do_not_disturb_on_outlined, '안 갔어요', AppColors.surface, AppColors.textSecondary),
      null => const Text('후기를 남기지 않았어요', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
    };
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        badge,
        if (arrival != null)
          Text(
            '길찾기 도착 ${VisitRules.clock(arrival!)}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: visitSuccessText),
          ),
      ],
    );
  }

  Widget _badge(IconData icon, String label, Color background, Color foreground) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(AppRadius.sm)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: foreground),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: foreground)),
        ],
      ),
    );
  }
}

/// 장소마다 남기기 창을 열고, 저장하면 아래 안내 + [되돌리기]. 저장한 후기를 돌려준다 (닫거나 실패하면 null).
/// 홈 카드·일정 상세·마이 › 다녀온 곳이 함께 쓴다.
/// [visit]: 지금 후기 (화면이 이번 실행에서 바꾼 것이 있으면 그것)
/// [onChanged]: 화면을 바로 바꿀 때 (저장 전에 새 후기로, 실패하거나 되돌리면 이전 후기로 다시 부른다)
Future<VisitRecord?> editVisitPlaces(
  BuildContext context, {
  required SavedScheduleRecord record,
  required VisitRecord visit,
  required String heading,
  ValueChanged<VisitRecord>? onChanged,
}) async {
  final stops = VisitRules.stopsOf(record);
  final picked = await showVisitPlacesSheet(context, heading: heading, stops: stops, visit: visit);
  if (picked == null || !context.mounted) return null;
  final messenger = ScaffoldMessenger.of(context);
  final updated = visit.copyWith(course: VisitRecord.courseFrom(picked), places: picked);
  // [되돌리기]가 다시 안 넣는 곳도 저장 전 모습 그대로 돌려놓게 미리 적어 둔다
  final skippedBefore = VisitService.instance.prefs.value.skipped;
  onChanged?.call(updated);
  try {
    await VisitService.instance.saveVisit(
      scheduleId: record.id,
      date: record.date,
      stops: stops,
      course: updated.course,
      places: picked,
      before: visit.places,
    );
  } catch (e) {
    debugPrint('장소 후기 저장 실패: $e');
    onChanged?.call(visit);
    messenger.showSnackBar(const SnackBar(content: Text('저장하지 못했어요. 잠시 후 다시 시도해 주세요.')));
    return null;
  }
  showVisitSavedSnack(
    messenger,
    message: VisitRules.savedMessage(
      VisitRules.newlyBadNames(stops, visit.places, picked),
      edited: visit.places.isNotEmpty,
    ),
    onUndo: () => restoreVisit(
      record: record,
      stops: stops,
      previous: visit,
      skipped: skippedBefore,
      onChanged: onChanged,
    ),
  );
  return updated;
}

/// [되돌리기]: 후기를 [previous]로, 이 코스 장소들의 다시 안 넣는 곳을 [skipped](저장 전 목록) 모습으로 되돌린다
Future<void> restoreVisit({
  required SavedScheduleRecord record,
  required List<VisitStop> stops,
  required VisitRecord previous,
  required List<SkippedPlace> skipped,
  ValueChanged<VisitRecord>? onChanged,
}) async {
  onChanged?.call(previous);
  try {
    await VisitService.instance.saveVisit(
      scheduleId: record.id,
      date: record.date,
      stops: stops,
      course: previous.course,
      places: previous.places,
      restoreSkipped: skipped,
    );
  } catch (e) {
    debugPrint('후기 되돌리기 실패: $e');
  }
}

/// 장소 후기를 저장한 뒤 아래 안내 + [되돌리기]
void showVisitSavedSnack(
  ScaffoldMessengerState messenger, {
  required String message,
  required VoidCallback onUndo,
}) {
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 4),
        // Flutter 3.41은 버튼이 있으면 기본으로 계속 떠 있어서 시간이 지나면 닫히게 한다 (버그 점검 M8과 같은 이유)
        persist: false,
        action: SnackBarAction(label: '되돌리기', onPressed: onUndo),
      ),
    );
}
