import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../services/verified_place_service.dart';
import '../widgets/hot_place_sheet.dart';
import '../widgets/verified_places_section.dart';

/// 검증된 동네 맛집 '모두 보기' (시안 캔버스 V3)
/// 기준 위치에서 걸어서 20분 안 전부, 전체 / 식사 / 카페·빵으로 나눠 보기 + '어떻게 골랐나요?'
class VerifiedPlacesScreen extends StatefulWidget {
  /// '남가좌동' (동네를 모르면 위치 이름)
  final String where;

  /// 홈에서 계산한 목록 (보여 줄 순서대로)
  final List<NearbyVerified> items;
  final VerifiedPlaceData data;

  const VerifiedPlacesScreen({super.key, required this.where, required this.items, required this.data});

  @override
  State<VerifiedPlacesScreen> createState() => _VerifiedPlacesScreenState();
}

class _VerifiedPlacesScreenState extends State<VerifiedPlacesScreen> {
  static const String _all = '전체';
  static const String _meal = '식사';
  static const String _cafe = '카페·빵';

  String _filter = _all;

  List<NearbyVerified> _of(String filter) => switch (filter) {
        _meal => widget.items.where((e) => !e.place.isCafeOrBakery).toList(),
        _cafe => widget.items.where((e) => e.place.isCafeOrBakery).toList(),
        _ => widget.items,
      };

  @override
  Widget build(BuildContext context) {
    final shown = _of(_filter);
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
        title: const Text('검증된 동네 맛집', style: AppText.title3),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: Row(
              children: [
                const Icon(Icons.place, size: 16, color: AppColors.primary),
                const SizedBox(width: 4),
                Expanded(child: Text('${widget.where} 근처 · 걸어서 20분 안', style: AppText.label)),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              children: [
                for (final f in const [_all, _meal, _cafe]) ...[
                  _FilterChip(
                    label: '$f ${_of(f).length}',
                    selected: f == _filter,
                    onTap: () => setState(() => _filter = f),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (shown.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 24, 20, 8),
              child: Text('이 종류는 걸어서 20분 안에 없어요', style: AppText.caption),
            )
          else
            for (final item in shown)
              VerifiedPlaceRow(
                item: item,
                onTap: () => showVerifiedPlaceSheet(context, item: item, data: widget.data),
              ),
          _HowBox(data: widget.data),
        ],
      ),
    );
  }
}

/// 고르는 칩: 고르면 연한 주황 바탕 + 주황 테두리 (홈 동네 칩과 같은 모양)
class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.primarySoft : AppColors.chipBackground,
      shape: StadiumBorder(
        side: BorderSide(color: selected ? AppColors.primarySoftBorder : AppColors.chipBorder),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Center(
            child: Text(
              label,
              style: AppText.label.copyWith(
                color: selected ? AppColors.primaryText : AppColors.textSecondary,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// '어떻게 골랐나요?'
class _HowBox extends StatelessWidget {
  final VerifiedPlaceData data;

  const _HowBox({required this.data});

  @override
  Widget build(BuildContext context) {
    const lines = [
      '한국관광공사 맛집차트(T맵 목적지 검색)에서 구마다 전체·종류별 현지인·외지인 TOP 10',
      '프랜차이즈도 넣고, 걸어서 20분 안만',
      '구 전체 순위에 오른 곳 먼저, 현지인 순위 먼저',
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('어떻게 골랐나요?', style: AppText.headline),
          const SizedBox(height: 8),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('·  ', style: AppText.caption),
                  Expanded(child: Text(line, style: AppText.caption)),
                ],
              ),
            ),
          const SizedBox(height: 6),
          Text(
            '${data.fullMonthLabel} 기준 · 매달 새 순위로 바뀌어요',
            style: AppText.small.copyWith(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}
