import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../data/activity_catalog.dart';
import 'selectable_chip.dart';

/// 설문 '하고 싶은 활동' 두 단계 칩 (2026-12-03 활동 세분화 A안: 그 자리에서 펼치기).
/// - 대분류 칩을 누르면 고르고, 칩 묶음 아래 회색 칸에 하위 칩이 펼쳐진다. '알아서'가 기본이다.
/// - 하위를 고르면 '알아서'가 꺼진다. '알아서'를 다시 누르면 고른 하위를 비운다.
/// - 다른 대분류를 고르면 앞의 칸은 '운동 클라이밍, 볼링 · 바꾸기' 한 줄로 접힌다. 그 줄을 누르면 다시 펼친다.
/// - 고른 대분류 칩을 다시 누르면 빠진다.
/// - 활동 시간대([band])에 대부분 닫는 하위는 흐리게(점선) 보여 주고, 누르면 "도자기 — 밤 9시엔 대부분 닫혀 있어요"라고 알린다.
/// 저장값은 [ActivityCatalog] 설명대로 대분류 이름('알아서')과 하위 이름이 섞인 목록이다.
class ActivityPicker extends StatefulWidget {
  const ActivityPicker({
    super.key,
    required this.selected,
    required this.onChanged,
    this.band,
    this.timeLabel,
  });

  /// 지금 고른 값 (예전 칩이면 옮겨서 보여 준다)
  final List<String> selected;

  final ValueChanged<List<String>> onChanged;

  /// 활동 칸 시간대: 0 낮, 1 저녁, 2 밤 ([ActivityCatalog.bandAt]). 모르면 흐리게 하지 않는다.
  /// 화면은 엔진의 CourseApiService.plannedActivityStart(활동 칸 도착 시각 짐작)로 정한다.
  final int? band;

  /// 안내에 쓰는 활동 시각 (예: '저녁 7시', [timeLabelOf])
  final String? timeLabel;

  /// '낮 2시', '저녁 7시 반', '밤 9시', '오전 10시', '새벽 1시'
  static String timeLabelOf(DateTime at) {
    final h = at.hour;
    final word = switch (ActivityCatalog.bandAt(at)) {
      1 => '저녁',
      2 => h < 6 ? '새벽' : '밤',
      _ => h < 12 ? '오전' : '낮',
    };
    final hour12 = h % 12 == 0 ? 12 : h % 12;
    final minute = at.minute == 0 ? '' : (at.minute == 30 ? ' 반' : ' ${at.minute}분');
    return '$word $hour12시$minute';
  }

  @override
  State<ActivityPicker> createState() => _ActivityPickerState();
}

class _ActivityPickerState extends State<ActivityPicker> {
  /// 고른 대분류 (고른 순서)
  final List<String> _order = [];

  /// 대분류 → 고른 하위 (빈 목록이면 '알아서')
  final Map<String, List<String>> _picked = {};

  /// 펼친 대분류 (한 번에 하나)
  String? _open;

  @override
  void initState() {
    super.initState();
    _load(widget.selected);
  }

  @override
  void didUpdateWidget(covariant ActivityPicker old) {
    super.didUpdateWidget(old);
    // 화면이 값을 새로 채웠으면(모임 설문의 내 취향 불러오기 등) 다시 읽는다
    if (!_sameList(ActivityCatalog.migrate(widget.selected), _values())) {
      _load(widget.selected);
      if (_open != null && !_picked.containsKey(_open)) _open = null;
    }
  }

  static bool _sameList(List<String> a, List<String> b) =>
      a.length == b.length && [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

  void _load(List<String> values) {
    _order.clear();
    _picked.clear();
    for (final v in ActivityCatalog.migrate(values)) {
      final group = ActivityCatalog.groupOf(v)!;
      if (!_picked.containsKey(group.name)) {
        _order.add(group.name);
        _picked[group.name] = [];
      }
      if (!ActivityCatalog.isGroup(v)) _picked[group.name]!.add(v);
    }
  }

  List<String> _values() => [
        for (final g in _order) ...(_picked[g]!.isEmpty ? [g] : _picked[g]!),
      ];

  void _changed(VoidCallback change) {
    setState(change);
    widget.onChanged(_values());
  }

  void _tapGroup(ActivityGroup group) {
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

  void _tapKind(ActivityGroup group, ActivityKind? kind) {
    final list = _picked[group.name]!;
    if (kind != null && !list.contains(kind.label) && _dim(kind)) {
      _toast('${kind.label} — ${widget.timeLabel ?? '그 시간'}엔 대부분 닫혀 있어요');
      return;
    }
    _changed(() {
      if (kind == null) {
        list.clear();
      } else if (!list.remove(kind.label)) {
        list.add(kind.label);
      }
    });
  }

  bool _dim(ActivityKind kind) => widget.band != null && ActivityCatalog.closedInBand(kind, widget.band!);

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), duration: const Duration(milliseconds: 2400)));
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
            for (final group in ActivityCatalog.groups)
              SelectableChip(
                label: group.name,
                selected: _picked.containsKey(group.name),
                onTap: () => _tapGroup(group),
              ),
          ],
        ),
        if (_order.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('큰 갈래를 고르면 그 안에서 더 자세히 고를 수 있어요', style: note),
          ),
        if (_picked.containsKey('영화'))
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('영화는 2시간 넘게 만날 때 넣어요', style: note),
          ),
        for (final name in _order)
          if (ActivityCatalog.group(name)! case final group when group.kinds.isNotEmpty)
            _open == name ? _panel(group) : _summary(group),
      ],
    );
  }

  /// 펼친 칸: '운동 중에 특히?' + 하위 칩 + 흐린 칩 안내 + 표시 설명
  Widget _panel(ActivityGroup group) {
    final picked = _picked[group.name]!;
    final dims = group.kinds.where(_dim).toList();
    final badges = {
      for (final k in group.kinds)
        if (k.badge != null && !_dim(k)) k.badge!,
    };
    const small = TextStyle(fontFamily: AppText.fontFamily, fontSize: 12, height: 1.5, color: AppColors.textSecondary);
    return Container(
      key: ValueKey('activity-panel-${group.name}'),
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
          if (group.description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 12),
              child: Text(group.description, style: AppText.caption),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _KindChip(label: '알아서', selected: picked.isEmpty, onTap: () => _tapKind(group, null)),
              for (final k in group.kinds)
                _KindChip(
                  label: k.label,
                  badge: k.badge,
                  selected: picked.contains(k.label),
                  dim: _dim(k),
                  onTap: () => _tapKind(group, k),
                ),
            ],
          ),
          if (dims.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text('흐린 칩은 ${widget.timeLabel ?? '그 시간'}엔 대부분 닫혀 있어요', style: small),
            ),
          if (badges.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                [for (final b in ActivityCatalog.badgeLegend.keys) if (badges.contains(b)) ActivityCatalog.badgeLegend[b]!]
                    .join(' · '),
                style: small,
              ),
            ),
        ],
      ),
    );
  }

  /// 접힌 줄: '운동 클라이밍, 볼링 바꾸기 ⌄'
  Widget _summary(ActivityGroup group) {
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
          key: ValueKey('activity-summary-${group.name}'),
          onTap: () => setState(() => _open = group.name),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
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

/// 하위 칩: 14px, 작은 표시(예약·드묾 등) 붙음. 흐린 칩은 점선 테두리.
class _KindChip extends StatelessWidget {
  const _KindChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge,
    this.dim = false,
  });

  final String label;
  final String? badge;
  final bool selected;
  final bool dim;
  final VoidCallback onTap;

  static const _radius = BorderRadius.all(Radius.circular(999));
  static const _dimBorder = Color(0xFFD1D6DB);
  static const _tagText = Color(0xFF4E5968);
  static const _tagOnBackground = Color(0xFFFFE3D1);

  @override
  Widget build(BuildContext context) {
    // 이미 고른 하위는 그 시간에 닫혀도 고른 모양으로 둔다 (눌러서 뺄 수 있게)
    final faded = dim && !selected;
    final text = TextStyle(
      fontFamily: AppText.fontFamily,
      fontSize: 14,
      height: 1.3,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      color: faded ? AppColors.textTertiary : (selected ? AppColors.primaryDark : AppColors.textPrimary),
    );
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: text),
          if (badge != null) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: faded ? AppColors.surfaceSubtle : (selected ? _tagOnBackground : AppColors.dividerSoft),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                badge!,
                style: TextStyle(
                  fontFamily: AppText.fontFamily,
                  fontSize: 12,
                  height: 1.4,
                  fontWeight: FontWeight.w600,
                  color: faded ? AppColors.textTertiary : (selected ? AppColors.primaryText : _tagText),
                ),
              ),
            ),
          ],
        ],
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      enabled: !faded,
      child: InkWell(
        onTap: onTap,
        borderRadius: _radius,
        child: faded
            ? CustomPaint(painter: const _DashedBorder(color: _dimBorder), child: content)
            : AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                decoration: BoxDecoration(
                  color: selected ? AppColors.primarySoft : AppColors.background,
                  borderRadius: _radius,
                  border: Border.all(color: selected ? AppColors.primary : AppColors.divider),
                ),
                child: content,
              ),
      ),
    );
  }
}

/// 알약 모양 점선 테두리 (그 시간에 대부분 닫는 하위 칩)
class _DashedBorder extends CustomPainter {
  const _DashedBorder({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final path = Path()..addRRect(RRect.fromRectAndRadius(rect.deflate(0.5), Radius.circular(size.height / 2)));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 7) {
        canvas.drawPath(metric.extractPath(d, d + 4), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorder old) => old.color != color;
}
