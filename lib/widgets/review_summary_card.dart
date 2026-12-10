import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/review_summary_service.dart';

/// AI 맞춤 후기 요약 (docs/specs/ai_course.md 5번)
/// 이 약속의 설문 답에 맞춰, 블로그 후기에서 여러 사람이 공통으로 한 말만 보여 준다.
/// 'AI 후기 요약' / 키워드 칩(많이 나온 말 + 말한 사람 수) / 고른 칩의 한 문장과 출처 / 블로그 후기 N개 · 출처 보기
class ReviewSummaryCard extends StatefulWidget {
  final CourseStop stop;
  final ReviewContext reviewContext;

  const ReviewSummaryCard({
    super.key,
    required this.stop,
    required this.reviewContext,
  });

  @override
  State<ReviewSummaryCard> createState() => _ReviewSummaryCardState();
}

class _ReviewSummaryCardState extends State<ReviewSummaryCard> {
  late Future<ReviewSummary?> _summary = _load();

  Future<ReviewSummary?> _load() =>
      ReviewSummaryService().summarize(widget.stop, widget.reviewContext);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('AI 후기 요약', style: AppText.title3),
        const SizedBox(height: 12),
        FutureBuilder<ReviewSummary?>(
          future: _summary,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const _Loading();
            }
            if (snapshot.hasError) {
              // 검색·AI 오류나 시간 초과: 후기가 없는 것과 구분해서 다시 시도할 수 있게
              return Row(
                children: [
                  const Expanded(child: Text('후기를 불러오지 못했어요', style: AppText.label)),
                  TextButton(
                    onPressed: () => setState(() => _summary = _load()),
                    child: const Text('다시 시도'),
                  ),
                ],
              );
            }
            final summary = snapshot.data;
            if (summary == null || summary.isEmpty) {
              return const Text('아직 여러 사람이 공통으로 말한 후기가 없어요', style: AppText.label);
            }
            return ReviewKeywordSummary(summary: summary);
          },
        ),
      ],
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textTertiary),
          ),
          SizedBox(width: 10),
          Text('블로그 후기를 읽고 있어요', style: AppText.label),
        ],
      ),
    );
  }
}

/// 불러온 후기 요약: 키워드 칩을 누르면 아래 상자의 문장·출처가 그 칩 내용으로 바뀐다.
class ReviewKeywordSummary extends StatefulWidget {
  final ReviewSummary summary;

  const ReviewKeywordSummary({super.key, required this.summary});

  @override
  State<ReviewKeywordSummary> createState() => _ReviewKeywordSummaryState();
}

class _ReviewKeywordSummaryState extends State<ReviewKeywordSummary> {
  /// 고른 칩 (처음엔 가장 중요한 주제)
  int _selected = 0;
  bool _showSources = false;

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    final points = summary.points;
    final index = _selected.clamp(0, points.length - 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 8,
          children: [
            for (var i = 0; i < points.length; i++)
              _KeywordChip(
                point: points[i],
                selected: i == index,
                onTap: () => setState(() => _selected = i),
              ),
          ],
        ),
        const SizedBox(height: 12),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: _quote(points[index], key: ValueKey(index)),
        ),
        // 피하고 싶다고 한 주제인데 후기에 말이 없을 때 (예: 웨이팅에 대한 후기는 찾지 못했어요)
        for (final note in summary.missingNotes)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(note, style: AppText.small),
          ),
        const SizedBox(height: 10),
        InkWell(
          onTap: () => setState(() => _showSources = !_showSources),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '블로그 후기 ${summary.sources.length}개 · ${_showSources ? '출처 접기' : '출처 보기'}',
                  style: AppText.caption.copyWith(color: AppColors.textTertiary),
                ),
                Icon(
                  _showSources ? Icons.expand_less_rounded : Icons.chevron_right_rounded,
                  size: 18,
                  color: AppColors.textTertiary,
                ),
              ],
            ),
          ),
        ),
        if (_showSources) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 80,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: summary.sources.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) => _sourceCard(i, summary.sources[i]),
            ),
          ),
        ],
      ],
    );
  }

  /// 고른 칩의 한 문장 + 말한 사람 (누르면 첫 번째 근거 글)
  Widget _quote(ReviewPoint point, {Key? key}) {
    final first = point.sources.first;
    final name = first.blogName.isEmpty ? '블로그 글' : first.blogName;
    final others = point.writerCount - 1;

    return Container(
      key: key,
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.format_quote_rounded, size: 22, color: AppColors.textTertiary),
          const SizedBox(height: 2),
          Text(point.text, style: AppText.bodyStrong),
          const SizedBox(height: 8),
          InkWell(
            onTap: () => _open(first.url),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    others > 0 ? '$name 외 $others명' : name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(color: AppColors.textTertiary),
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, size: 16, color: AppColors.textTertiary),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 출처 카드: 누르면 블로그 원문
  Widget _sourceCard(int i, BlogPost post) {
    return InkWell(
      onTap: () => _open(post.url),
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        width: 160,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.divider),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [post.blogName, post.dateLabel].where((s) => s.isNotEmpty).join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.small,
            ),
            const SizedBox(height: 3),
            Text(
              post.title.isNotEmpty ? post.title : post.contents,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.small.copyWith(color: AppColors.textPrimary),
            ),
          ],
        ),
      ),
    );
  }
}

/// 키워드 칩: "아늑한 분위기  3" (3 = 이 말을 한 블로거 수).
/// 아쉬운 점(피하고 싶다고 한 주제 포함)은 앱 주황, 나머지는 진한 회색. 고른 칩은 그 색으로 채운다.
class _KeywordChip extends StatelessWidget {
  final ReviewPoint point;
  final bool selected;
  final VoidCallback onTap;

  const _KeywordChip({
    required this.point,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = point.caution ? AppColors.primary : AppColors.textPrimary;
    final foreground = selected ? Colors.white : accent;
    final border = selected
        ? accent
        : point.caution
            ? AppColors.primaryLine
            : AppColors.divider;

    return Material(
      color: selected ? accent : AppColors.background,
      shape: StadiumBorder(side: BorderSide(color: border)),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: point.label),
                TextSpan(
                  text: '  ${point.writerCount}',
                  style: TextStyle(
                    fontWeight: FontWeight.w500,
                    color: foreground.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              height: 1.3,
              color: foreground,
            ),
          ),
        ),
      ),
    );
  }
}
