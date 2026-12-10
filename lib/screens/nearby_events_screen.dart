import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../services/nearby_event_service.dart';
import '../utils/kst.dart';
import '../widgets/nearby_event_sheet.dart';

/// 홈 '이번 주 근처 행사' > 전체 보기. 가까운 순 목록, 위 칩으로 종류만 골라 본다.
class NearbyEventsScreen extends StatefulWidget {
  final List<NearbyEvent> events;

  const NearbyEventsScreen({super.key, required this.events});

  @override
  State<NearbyEventsScreen> createState() => _NearbyEventsScreenState();
}

class _NearbyEventsScreenState extends State<NearbyEventsScreen> {
  static const String _all = '전체';

  /// 고를 수 있는 종류 (이번 목록에 있는 것만, 많은 순)
  late final List<String> _kinds = () {
    final counts = <String, int>{};
    for (final e in widget.events) {
      counts[e.kind] = (counts[e.kind] ?? 0) + 1;
    }
    final kinds = counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    return [_all, ...kinds];
  }();

  String _kind = _all;

  @override
  Widget build(BuildContext context) {
    final now = Kst.now();
    final today = DateTime(now.year, now.month, now.day);
    final events = _kind == _all ? widget.events : widget.events.where((e) => e.kind == _kind).toList();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18, color: AppColors.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          '이번 주 근처 행사',
          style: TextStyle(color: AppColors.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
        ),
      ),
      body: Column(
        children: [
          SizedBox(
            height: 44,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              scrollDirection: Axis.horizontal,
              itemCount: _kinds.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final kind = _kinds[index];
                final selected = kind == _kind;
                return ChoiceChip(
                  label: Text(kind),
                  selected: selected,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _kind = kind),
                  selectedColor: AppColors.primarySoft,
                  backgroundColor: AppColors.chipBackground,
                  side: BorderSide(color: selected ? AppColors.primary : AppColors.chipBorder),
                  labelStyle: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: selected ? AppColors.primaryDark : AppColors.textSecondary,
                  ),
                );
              },
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              itemCount: events.length + 1,
              separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.divider),
              itemBuilder: (context, index) {
                if (index == events.length) {
                  return const Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: Center(child: Text(NearbyEvent.attribution, style: AppText.small)),
                  );
                }
                final event = events[index];
                return InkWell(
                  onTap: () => showNearbyEventSheet(context, event),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          child: SizedBox(
                            width: 64,
                            height: 84,
                            child: event.imageUrl.isEmpty
                                ? _thumbFallback()
                                : Image.network(
                                    event.imageUrl,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => _thumbFallback(),
                                  ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${event.kind} · ${event.periodLabel(today)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                event.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.headline,
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${event.placeLabel} · ${event.distanceLabel}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.caption,
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _thumbFallback() => Container(
        color: AppColors.primarySoft,
        alignment: Alignment.center,
        child: const Icon(Icons.local_activity_outlined, color: AppColors.primary),
      );
}
