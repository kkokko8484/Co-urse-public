import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/group.dart';
import 'food_picker.dart';

/// 모임 설문 '중요한 순서대로 눌러 주세요' (2026-12-09 사용자 요청 A안, build/mockups/slot_rank_1209.html).
/// - 이번 코스의 칸(식사·카페·활동·술집 중 모임이 고른 것)을 누른 순서가 1·2·3순위. 칩 모양은 음식 순위([RankChip])와 같다.
/// - 고른 칩을 다시 누르면 빠지고 뒤 순위가 한 칸씩 당겨진다. 3순위까지.
/// - 안 고르면 칸마다 같은 무게로 본다 (지금까지와 같다). 코스에는 GroupRecommendService.slotFactor로 반영한다.
class SlotRankPicker extends StatelessWidget {
  const SlotRankPicker({
    super.key,
    required this.slots,
    required this.ranks,
    required this.onChanged,
  });

  /// 이번 코스의 칸 (코스 순서대로)
  final List<String> slots;

  /// 고른 순서 (1순위부터)
  final List<String> ranks;
  final ValueChanged<List<String>> onChanged;

  /// 이번 코스에 맞게 정리한 순위: 코스에 없는 칸은 빼고 3순위까지 (예전 답·코스 구성이 바뀐 경우)
  static List<String> tidy(List<String> ranks, List<String> slots) => [
        for (final slot in GroupSurveyAnswer.slotRanksFrom(ranks))
          if (slots.contains(slot)) slot,
      ];

  /// 칸이 둘 이상일 때만 묻는다 (하나면 순서가 없다)
  static bool asks(List<String> slots) => slots.toSet().length >= 2;

  void _tap(BuildContext context, String slot) {
    final next = List.of(ranks);
    if (next.contains(slot)) {
      next.remove(slot);
    } else if (next.length < GroupSurveyAnswer.maxSlotRanks) {
      next.add(slot);
    } else {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          content: Text('3순위까지 고를 수 있어요\n고른 칩을 다시 누르면 빠져요'),
          duration: Duration(seconds: 2),
        ));
      return;
    }
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 10,
          children: [
            for (final slot in slots.toSet())
              RankChip(
                key: ValueKey('slot-rank-$slot'),
                label: slot,
                rank: ranks.contains(slot) ? ranks.indexOf(slot) + 1 : null,
                onTap: () => _tap(context, slot),
              ),
          ],
        ),
        const SizedBox(height: 10),
        const Text('1순위일수록 내 취향에 가장 맞는 장소로 골라요.', style: AppText.caption),
      ],
    );
  }
}
