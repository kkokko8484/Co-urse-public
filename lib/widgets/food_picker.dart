import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../data/food_catalog.dart';
import 'option_grid.dart';

/// 설문 '먹고 싶은 음식' (2026-12-08 사용자 요청 A안: 누른 순서 = 순위, 세부 종류는 그 자리에서 펼치기).
/// - 갈래 칩(한식·양식 …)을 누르면 고르고, 칩 안에 1·2·3 순위 숫자가 붙는다. 3개까지.
/// - 고른 칩을 다시 누르면 빠지고, 뒤 순위가 한 칸씩 당겨진다.
/// - 고른 갈래 아래 회색 칸에 세부 칩이 펼쳐진다 ('한식 중에 특히?' + '알아서'). 세부는 여러 개 골라도 된다.
/// - 다른 갈래를 고르면 앞의 칸은 '1 한식 국물요리, 면요리 바꾸기 ⌄' 한 줄로 접힌다. 그 줄을 누르면 다시 펼친다.
/// - 칩에 없는 음식은 아래 칸에 직접 적는다 (순위 칩 뒤에 들어간다).
/// 저장값은 [FoodCatalog] 설명대로 갈래 이름('알아서'), 세부 이름, 직접 적은 음식이 섞인 순서 있는 목록이다.
/// 칩이든 적은 음식이든 하나만 있으면 된다.
class FoodPicker extends StatefulWidget {
  const FoodPicker({super.key, required this.selected, required this.onChanged});

  /// 지금 고른 값 (예전 답이면 [FoodCatalog.normalize]로 옮겨서 보여 준다)
  final List<String> selected;

  final ValueChanged<List<String>> onChanged;

  @override
  State<FoodPicker> createState() => _FoodPickerState();
}

class _FoodPickerState extends State<FoodPicker> {
  /// 고른 갈래 (순위대로)
  final List<String> _order = [];

  /// 갈래 → 고른 세부 (빈 목록이면 '알아서')
  final Map<String, List<String>> _picked = {};

  /// 직접 적은 음식
  final List<String> _typed = [];

  /// 펼친 갈래 (한 번에 하나)
  String? _open;

  @override
  void initState() {
    super.initState();
    _load(widget.selected);
    // 예전 답(4개 넘게 고름·디저트 등)을 옮겼으면 화면 값도 맞춘다
    if (!_same(widget.selected, _values())) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onChanged(_values());
      });
    }
  }

  @override
  void didUpdateWidget(covariant FoodPicker old) {
    super.didUpdateWidget(old);
    // 화면이 값을 새로 채웠으면(모임 설문의 내 취향 불러오기 등) 다시 읽는다.
    // (적는 칸에 칩 이름을 적어도 적는 중에는 다시 읽지 않게 둘 다 정리해서 견준다)
    if (!_same(_trimmed(widget.selected), _trimmed(_values()))) {
      _load(widget.selected);
      if (_open != null && !_picked.containsKey(_open)) _open = null;
    }
  }

  static bool _same(List<String> a, List<String> b) =>
      a.length == b.length && [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

  /// 화면에 보여 줄 값: 정리하고, 갈래는 3순위까지
  static List<String> _trimmed(List<String> values) {
    final list = FoodCatalog.normalize(values);
    final keep = FoodCatalog.rankedGroups(list).take(FoodCatalog.maxRanks).toSet();
    return [
      for (final v in list)
        if (FoodCatalog.groupOf(v) case final g?) ...[if (keep.contains(g.name)) v] else v,
    ];
  }

  void _load(List<String> values) {
    _order.clear();
    _picked.clear();
    _typed.clear();
    for (final v in _trimmed(values)) {
      final group = FoodCatalog.groupOf(v);
      if (group == null) {
        _typed.add(v);
        continue;
      }
      if (!_picked.containsKey(group.name)) {
        _order.add(group.name);
        _picked[group.name] = [];
      }
      if (!FoodCatalog.isGroup(v)) _picked[group.name]!.add(v);
    }
  }

  List<String> _values() => [
        for (final g in _order) ...(_picked[g]!.isEmpty ? [g] : _picked[g]!),
        ..._typed,
      ];

  void _changed(VoidCallback change) {
    setState(change);
    widget.onChanged(_values());
  }

  void _tapGroup(FoodGroup group) {
    if (!_picked.containsKey(group.name) && _order.length >= FoodCatalog.maxRanks) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          content: Text('음식은 3순위까지 고를 수 있어요\n고른 칩을 다시 누르면 빠져요'),
          duration: Duration(milliseconds: 2400),
        ));
      return;
    }
    _changed(() {
      if (_picked.remove(group.name) != null) {
        _order.remove(group.name);
        if (_open == group.name) _open = null;
      } else {
        _picked[group.name] = [];
        _order.add(group.name);
        if (group.kinds.isNotEmpty) _open = group.name;
      }
    });
  }

  void _tapKind(FoodGroup group, FoodKind? kind) {
    final list = _picked[group.name]!;
    _changed(() {
      if (kind == null) {
        list.clear();
      } else if (!list.remove(kind.label)) {
        list.add(kind.label);
      }
    });
  }

  void _onTyped(String text) {
    final foods = <String>[];
    for (final f in text.split(RegExp(r'[,，·]'))) {
      final food = f.trim();
      if (food.isNotEmpty && food != '기타' && !foods.contains(food)) foods.add(food);
    }
    _typed
      ..clear()
      ..addAll(foods);
    widget.onChanged(_values());
  }

  int? _rankOf(String groupName) {
    final i = _order.indexOf(groupName);
    return i < 0 ? null : i + 1;
  }

  @override
  Widget build(BuildContext context) {
    const note = TextStyle(fontFamily: AppText.fontFamily, fontSize: 13, height: 1.45, color: AppColors.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 10,
          children: [
            for (final group in FoodCatalog.groups)
              RankChip(
                key: ValueKey('food-chip-${group.name}'),
                label: group.name,
                rank: _rankOf(group.name),
                onTap: () => _tapGroup(group),
              ),
          ],
        ),
        if (_order.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('먼저 누른 음식이 1순위예요 (3개까지)', style: note),
          ),
        for (final name in _order)
          if (FoodCatalog.group(name)! case final group when group.kinds.isNotEmpty)
            _open == name ? _panel(group) : _summary(group),
        const SizedBox(height: 14),
        Text('칩에 없는 음식은 직접 적어 주세요', style: AppText.small.copyWith(color: AppColors.textSecondary)),
        const SizedBox(height: 6),
        CustomNoteField(
          hintText: '예: 마라탕, 곱창, 낙곱새 (쉼표로 여러 개)',
          initialValue: _typed.join(', '),
          onChanged: _onTyped,
        ),
      ],
    );
  }

  /// 펼친 칸: '한식 중에 특히?' + 세부 칩
  Widget _panel(FoodGroup group) {
    final picked = _picked[group.name]!;
    return Container(
      key: ValueKey('food-panel-${group.name}'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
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
              RankDot(rank: _rankOf(group.name)!),
              const SizedBox(width: 8),
              Expanded(child: Text('${group.name} 중에 특히?', style: AppText.bodyStrong)),
              InkWell(
                onTap: () => setState(() => _open = null),
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: const Padding(
                  padding: EdgeInsets.fromLTRB(8, 4, 0, 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('접기', style: AppText.caption),
                      Icon(Icons.keyboard_arrow_up, size: 18, color: AppColors.textSecondary),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _KindChip(label: '알아서', selected: picked.isEmpty, onTap: () => _tapKind(group, null)),
              for (final k in group.kinds)
                _KindChip(label: k.label, selected: picked.contains(k.label), onTap: () => _tapKind(group, k)),
            ],
          ),
        ],
      ),
    );
  }

  /// 접힌 줄: '1 한식 국물요리, 면요리 바꾸기 ⌄'
  Widget _summary(FoodGroup group) {
    final picked = _picked[group.name]!;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: AppColors.background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: const BorderSide(color: AppColors.divider),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('food-summary-${group.name}'),
          onTap: () => setState(() => _open = group.name),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                RankDot(rank: _rankOf(group.name)!),
                const SizedBox(width: 8),
                Text(group.name, style: AppText.bodyStrong.copyWith(color: AppColors.primaryText, height: 1.4)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    picked.isEmpty ? '알아서 골라요' : picked.join(', '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body.copyWith(height: 1.4),
                  ),
                ),
                const Text('바꾸기', style: AppText.caption),
                const Icon(Icons.keyboard_arrow_down, size: 18, color: AppColors.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 순위 숫자 동그라미 (주황 바탕 흰 글자)
class RankDot extends StatelessWidget {
  const RankDot({required this.rank});

  final int rank;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
      child: Text(
        '$rank',
        style: const TextStyle(
          fontFamily: AppText.fontFamily,
          fontSize: 12,
          height: 1.1,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }
}

/// 갈래 칩: 설문 칩([SelectableChip])과 같은 모양, 고르면 앞에 순위 숫자.
/// 모임 설문의 칸 순위(slot_rank_picker.dart)도 같은 칩을 쓴다 (2026-12-09)
class RankChip extends StatelessWidget {
  const RankChip({super.key, required this.label, required this.rank, required this.onTap});

  final String label;

  /// 순위 (고르지 않았으면 null)
  final int? rank;
  final VoidCallback onTap;

  static const _radius = BorderRadius.all(Radius.circular(999));

  @override
  Widget build(BuildContext context) {
    final selected = rank != null;
    return Semantics(
      button: true,
      selected: selected,
      label: selected ? '$rank순위 $label' : label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: _radius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: EdgeInsets.fromLTRB(selected ? 8 : 16, 10, 16, 10),
          decoration: BoxDecoration(
            color: selected ? AppColors.primarySoft : AppColors.background,
            borderRadius: _radius,
            border: Border.all(color: selected ? AppColors.primary : AppColors.divider),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                RankDot(rank: rank!),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.3,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? AppColors.primaryDark : AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 세부 칩: 14px (활동 하위 칩과 같은 모양)
class _KindChip extends StatelessWidget {
  const _KindChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  static const _radius = BorderRadius.all(Radius.circular(999));

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: _radius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppColors.primarySoft : AppColors.background,
            borderRadius: _radius,
            border: Border.all(color: selected ? AppColors.primary : AppColors.divider),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: AppText.fontFamily,
              fontSize: 14,
              height: 1.3,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? AppColors.primaryDark : AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
