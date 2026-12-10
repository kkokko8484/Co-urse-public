import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../data/survey_values.dart';
import '../services/place_conditions.dart';
import 'option_grid.dart';

/// 칸별 자리 조건 고르기 (2026-12-03 설문 바꾸기 3단계: 모든 칸 공통 '분위기' 하나 대신)
/// 2026-12-10 사용자 요청: 칩 말을 카카오맵 장소 화면의 키워드(분위기·좌석·시설)와 같게 ([PlaceConditions.shown])
/// - 칸마다(식사·카페·술집) 하나씩, 안 골라도 된다. 고른 칩을 다시 누르면 풀린다.
/// - 공통(주차·매장 안 화장실)은 여러 개.
/// - 고른 조건 아래에 무엇을 보고 찾는지 한 줄로 알려 준다 (후기로 확인 / 업종으로 찾기).
/// - 카페 줄 제목 옆에 카페 종류(상관없음·동네 카페·프랜차이즈)를 작게 고른다 ([onCafeKindChanged]가 있을 때).
///   2026-12-08 피드백 "약속 정보 화면에서 카페만 종류를 따로 묻는 게 어색하다"로 그 화면에서 옮겼다 (시안 3안).
///   자리 조건과 따로 골라서 '프랜차이즈 + 넓은 자리'처럼 같이 고를 수 있다.
/// [selected]는 저장 값 그대로 ('식사:단체석', '주차'). 칩을 누르면 바로 고치고 [onChanged]를 부른다.
/// 혼자 코스의 취향 화면과 모임 설문 화면이 같이 쓴다.
class PlaceConditionPicker extends StatelessWidget {
  /// 보여 줄 칸 (식사·카페·술집 중, [slotsFor])
  final List<String> slots;
  final Set<String> selected;
  final VoidCallback onChanged;

  /// 보여 주지 않을 칸 조건 (혼자면 단체석, [PlaceConditions.notForSolo]). 골라 둔 값은 지우지 않고 칩·설명만 숨긴다
  /// (엔진은 [CourseFlowData.activeConditions]로 쓰지 않는다. 내 취향에 저장한 값은 그대로)
  final Set<String> hidden;

  /// 카페 종류: '동네' / '프랜차이즈', null이면 상관없음 ([SurveyValues.cafeKindNames])
  final String? cafeKind;

  /// 카페 종류를 고르면 부른다. null이면 카페 종류를 보여 주지 않는다
  final ValueChanged<String?>? onCafeKindChanged;

  const PlaceConditionPicker({
    super.key,
    required this.slots,
    required this.selected,
    required this.onChanged,
    this.hidden = const {},
    this.cafeKind,
    this.onCafeKindChanged,
  });

  /// 코스 구성에 맞는 칸. 코스 구성을 안 골랐거나(AI가 정함) 내 취향 편집이면 [all]로 세 칸 다.
  /// 술집은 코스 구성에 술집을 넣었을 때만 (AI가 정할 때는 술집 칸을 넣지 않는다)
  static List<String> slotsFor(List<String> courseSlots, {bool all = false}) => [
        for (final slot in PlaceConditions.bySlot.keys)
          if (all || (courseSlots.isEmpty ? slot != '술집' : courseSlots.contains(slot))) slot,
      ];

  void _toggleSlot(String slot, String label) {
    final key = PlaceConditions.key(slot, label);
    final had = selected.contains(key);
    selected.removeWhere((v) => PlaceConditions.slotOf(v) == slot);
    if (!had) selected.add(key);
    onChanged();
  }

  void _toggleCommon(String label) {
    if (!selected.remove(label)) selected.add(label);
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    if (slots.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final slot in slots) ...[
          if (slot == '카페' && onCafeKindChanged != null)
            _CafeRowTitle(kind: SurveyValues.cafeKind(cafeKind), onChanged: onCafeKindChanged!)
          else
            _RowTitle(slot),
          OptionChips(
            options: [
              for (final label in PlaceConditions.bySlot[slot]!)
                if (!hidden.contains(label)) label,
            ],
            selected: {
              for (final v in selected)
                if (PlaceConditions.slotOf(v) == slot) PlaceConditions.labelOf(v),
            },
            onToggle: (label) => _toggleSlot(slot, label),
            labelOf: PlaceConditions.shown,
          ),
          if (PlaceConditions.forSlot(selected.toList(), slot) case final label? when !hidden.contains(label))
            _Description(label),
          const SizedBox(height: 16),
        ],
        const _RowTitle('공통', hint: '여러 개 가능'),
        OptionChips(
          options: PlaceConditions.common,
          selected: {for (final v in selected) if (PlaceConditions.slotOf(v) == null) v},
          onToggle: _toggleCommon,
          labelOf: PlaceConditions.shown,
        ),
        for (final label in PlaceConditions.common)
          if (selected.contains(label)) _Description(label),
      ],
    );
  }
}

class _RowTitle extends StatelessWidget {
  final String text;
  final String? hint;

  const _RowTitle(this.text, {this.hint});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: text, style: AppText.label.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.w600)),
            if (hint != null) TextSpan(text: '  $hint', style: AppText.small),
          ],
        ),
      ),
    );
  }
}

/// 카페 줄 제목 + 오른쪽에 카페 종류 작게 고르기 (시안 3안, 2026-12-08)
/// 회색 바탕 안에 세 칸, 고른 칸만 흰 바탕 + 주황 글자. 늘 하나가 골라져 있다 (기본 상관없음).
class _CafeRowTitle extends StatelessWidget {
  final String? kind;
  final ValueChanged<String?> onChanged;

  const _CafeRowTitle({required this.kind, required this.onChanged});

  /// (화면 이름, 저장 값). 저장 값 null이 상관없음
  static final List<(String, String?)> options = [
    ('상관없음', null),
    for (final e in SurveyValues.cafeKindNames.entries) (e.value, e.key),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Text('카페', style: AppText.label.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.w600)),
          const SizedBox(width: 12),
          // 좁은 화면에서는 글자를 줄여서라도 한 줄에 둔다
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: AppColors.dividerSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (label, value) in options)
                        _CafeKindOption(
                          label: label,
                          selected: kind == value,
                          onTap: () => onChanged(value),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CafeKindOption extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _CafeKindOption({required this.label, required this.selected, required this.onTap});

  static const _radius = BorderRadius.all(Radius.circular(999));

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        key: ValueKey('cafeKind:$label'),
        onTap: onTap,
        borderRadius: _radius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? AppColors.background : Colors.transparent,
            borderRadius: _radius,
            boxShadow: selected
                ? const [BoxShadow(color: Color(0x1F191F28), blurRadius: 3, offset: Offset(0, 1))]
                : null,
          ),
          child: Text(
            label,
            maxLines: 1,
            style: AppText.caption.copyWith(
              color: selected ? AppColors.primaryDark : AppColors.textSecondary,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

/// 고른 조건의 뜻 한 줄 (예: "단체석 · 여럿이 앉을 자리가 있다는 후기가 있는 곳")
class _Description extends StatelessWidget {
  final String label;

  const _Description(this.label);

  @override
  Widget build(BuildContext context) {
    final description = PlaceConditions.descriptions[label];
    if (description == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.info_outline_rounded, size: 14, color: AppColors.primaryDark),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: PlaceConditions.shown(label), style: const TextStyle(fontWeight: FontWeight.w600)),
                  TextSpan(text: ' · $description'),
                ],
              ),
              style: AppText.caption.copyWith(color: AppColors.primaryDark),
            ),
          ),
        ],
      ),
    );
  }
}
