import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/review_summary_service.dart';

/// AI 맞춤 후기 요약 카드 (docs/specs/ai_course.md 5번)
/// 이 약속의 설문 답에 맞춰, 블로그 후기에서 여러 사람이 공통으로 한 말만 보여 준다.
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

  static const _mint = AppColors.ai;
  static const _danger = AppColors.danger;

  bool _showAllSources = false;

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.aiSoft,
        borderRadius: BorderRadius.circular(16),
      ),
      child: FutureBuilder<ReviewSummary?>(
        future: _summary,
        builder: (context, snapshot) {
          final loading = snapshot.connectionState != ConnectionState.done;
          final summary = snapshot.data;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.auto_awesome, size: 17, color: _mint),
                  SizedBox(width: 6),
                  Text(
                    'AI 맞춤 후기 요약',
                    style: AppText.bodyStrong,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: _mint),
                      ),
                      SizedBox(width: 10),
                      Text(
                        '블로그 후기를 읽고 있어요',
                        style: AppText.caption,
                      ),
                    ],
                  ),
                )
              else if (snapshot.hasError)
                // 검색·AI 오류나 시간 초과: 후기가 없는 것과 구분해서 다시 시도할 수 있게
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '후기 요약을 불러오지 못했어요.',
                        style: AppText.caption,
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _summary = _load()),
                      child: const Text('다시 시도'),
                    ),
                  ],
                )
              else if (summary == null || summary.isEmpty)
                const Text(
                  '여러 사람이 공통으로 말한 내용을 아직 찾지 못했어요.\n카카오맵에서 직접 후기를 확인해 보세요.',
                  style: AppText.caption,
                )
              else
                ..._content(summary),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _content(ReviewSummary summary) {
    final sources =
        _showAllSources ? summary.sources : summary.sources.take(3).toList();

    return [
      // 어떤 설문 답 기준으로 요약했는지
      Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final tag in summary.tags)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                tag,
                style: AppText.small.copyWith(color: AppColors.textSecondary),
              ),
            ),
          Text(
            '블로그 후기 ${summary.sources.length}개 · 광고 제외 · 최근 1년',
            style: AppText.small,
          ),
        ],
      ),
      const SizedBox(height: 10),
      for (final point in summary.points) _pointRow(point),
      for (final note in summary.missingNotes)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            note,
            style: AppText.small,
          ),
        ),
      const SizedBox(height: 4),
      InkWell(
        onTap: () => setState(() => _showAllSources = !_showAllSources),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _showAllSources ? '출처 접기' : '출처 ${summary.sources.length}건 전체보기',
              style: AppText.caption.copyWith(
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            Icon(
              _showAllSources ? Icons.expand_less : Icons.chevron_right,
              size: 18,
              color: AppColors.textSecondary,
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      SizedBox(
        height: 74,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: sources.length,
          separatorBuilder: (_, __) => const SizedBox(width: 6),
          itemBuilder: (_, i) => _sourceCard(i, sources[i]),
        ),
      ),
      const SizedBox(height: 10),
      const Row(
        children: [
          Icon(Icons.info_outline, size: 13, color: AppColors.textTertiary),
          SizedBox(width: 4),
          Expanded(
            child: Text(
              'AI 요약이라 정확하지 않은 정보가 있을 수 있어요',
              style: AppText.small,
            ),
          ),
        ],
      ),
    ];
  }

  /// [분위기] 조용하고 테이블 간격이 넓대요 (윤쏘s +2)
  Widget _pointRow(ReviewPoint point) {
    final first = point.sources.first;
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 1),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: point.caution ? AppColors.dangerSoft : AppColors.background,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(
              point.topic,
              style: AppText.small.copyWith(
                color: point.caution ? _danger : AppColors.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${point.text} ',
                  style: AppText.caption.copyWith(color: AppColors.textPrimary),
                ),
                // 출처 칩: 누르면 첫 번째 근거 글
                InkWell(
                  onTap: () => _open(first.url),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      point.sources.length > 1
                          ? '${first.blogName} +${point.sources.length - 1}'
                          : first.blogName,
                      style: AppText.small.copyWith(color: AppColors.textSecondary),
                    ),
                  ),
                ),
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
        width: 150,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${i + 1} ${post.blogName} · ${post.dateLabel}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.small,
            ),
            const SizedBox(height: 3),
            Text(
              post.contents,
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
