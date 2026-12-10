import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../services/ride_leg_service.dart';
import '../services/transit_arrival_service.dart';
import '../services/travel_time_service.dart';
import 'course_timeline.dart';

/// 대중교통 '타는 법' 아래 창 (2026-12-07): 카카오맵으로 나가지 않고 앱 안에서
/// 어디까지 걷고, 무엇을 타고, 어디서 내리는지 보여 준다.
/// 12/08: 타는 곳마다 버스·지하철 실시간 도착을 붙인다 (서버 transitArrivals). 못 받으면 [카카오맵 길찾기]로.
///
/// 단계는 카카오 대중교통 길찾기 응답([RideLegInfo.steps])에서 오고, 저장하지 않는다.
Future<void> showTransitSteps(
  BuildContext context, {
  required RideLegInfo info,
  required String fromName,
  required int toNumber,
  required String toName,
  required VoidCallback onOpenMap,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    builder: (_) => TransitStepsSheet(
      info: info,
      fromName: fromName,
      toNumber: toNumber,
      toName: toName,
      onOpenMap: onOpenMap,
    ),
  );
}

class TransitStepsSheet extends StatefulWidget {
  final RideLegInfo info;
  final String fromName;
  final int toNumber;
  final String toName;
  final VoidCallback onOpenMap;

  /// 테스트에서 가짜 서버를 넣는다
  final TransitArrivalService? arrivalService;

  const TransitStepsSheet({
    super.key,
    required this.info,
    required this.fromName,
    required this.toNumber,
    required this.toName,
    required this.onOpenMap,
    this.arrivalService,
  });

  @override
  State<TransitStepsSheet> createState() => _TransitStepsSheetState();
}

class _TransitStepsSheetState extends State<TransitStepsSheet> {
  late final TransitArrivalService _service = widget.arrivalService ?? TransitArrivalService();

  /// 타는 것 차례대로 도착 목록. null이면 아직 모름(불러오는 중) 또는 실패
  List<List<TransitArrival>>? _arrivals;
  bool _loading = false;
  bool _failed = false;
  DateTime? _at;

  RideLegInfo get info => widget.info;
  String get fromName => widget.fromName;
  int get toNumber => widget.toNumber;
  String get toName => widget.toName;
  VoidCallback get onOpenMap => widget.onOpenMap;

  List<TransitRide> get _rides => [for (final s in info.steps) if (s.ride != null) s.ride!];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_rides.isEmpty || _loading) return;
    setState(() => _loading = true);
    final got = await _service.arrivals(_rides);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = got == null || got.every((a) => a.isEmpty);
      if (got != null) _arrivals = got;
      _at = DateTime.now();
    });
  }

  /// steps[i]가 몇 번째 타는 것인지 (걷기는 -1)
  int _rideIndexOf(List<TransitStep> steps, int i) {
    if (steps[i].ride == null) return -1;
    return steps.take(i).where((s) => s.ride != null).length;
  }

  /// 타는 것 하나의 실시간 줄 상태
  _Live? _liveOf(int rideIndex) {
    if (rideIndex < 0 || rideIndex >= TransitArrivalService.maxRides) return null;
    final list = _arrivals;
    if (list == null) return _loading ? const _Live.loading() : null;
    if (rideIndex >= list.length || list[rideIndex].isEmpty) return const _Live.none();
    return _Live(list[rideIndex]);
  }

  /// '오후 3:12 기준'
  String get _atLabel {
    final at = _at;
    if (at == null) return '';
    final h = at.hour;
    final m = at.minute.toString().padLeft(2, '0');
    return '${h < 12 ? '오전' : '오후'} ${h % 12 == 0 ? 12 : h % 12}:$m 기준';
  }

  /// '대중교통 31분 · 1,550원 · 갈아타기 1번'
  String get _summary => [
        info.headline,
        if (info.fareLabel.isNotEmpty) info.fareLabel,
        if (info.transfers > 0) '갈아타기 ${info.transfers}번',
      ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final steps = info.steps;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 손잡이는 앱 테마의 아래 창 손잡이를 쓴다 (12/07 기기: 둘이 겹쳐 보였다)
              Text('$fromName → $toNumber번 $toName',
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title3),
              const SizedBox(height: 4),
              Text(_summary, style: AppText.caption),
              const SizedBox(height: 18),
              Flexible(
                child: steps.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text('자세한 타는 법을 불러오지 못했어요. 카카오맵에서 확인해 주세요.', style: AppText.caption),
                      )
                    : SingleChildScrollView(
                        child: Column(
                          children: [
                            for (var i = 0; i < steps.length; i++)
                              _StepRow(
                                step: steps[i],
                                title: _titleOf(steps, i),
                                last: i == steps.length - 1,
                                live: _liveOf(_rideIndexOf(steps, i)),
                              ),
                          ],
                        ),
                      ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Icon(Icons.schedule_rounded, size: 15, color: AppColors.textTertiary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _rides.isEmpty || (_failed && !_loading)
                          ? '버스·지하철 실시간 도착은 카카오맵에서 볼 수 있어요'
                          : _loading
                              ? '실시간 도착을 불러오는 중이에요'
                              : '실시간 도착 · $_atLabel',
                      style: AppText.small,
                    ),
                  ),
                  if (_rides.isNotEmpty)
                    SizedBox(
                      height: 28,
                      child: TextButton.icon(
                        key: const ValueKey('transit-refresh'),
                        onPressed: _loading ? null : _load,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          visualDensity: VisualDensity.compact,
                          foregroundColor: AppColors.textSecondary,
                        ),
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('새로고침', style: AppText.small),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    onOpenMap();
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                  ),
                  icon: const Icon(Icons.map_outlined, size: 20),
                  label: const Text('카카오맵 길찾기', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 한 단계의 첫 줄.
  /// 걷기: '통인시장종로구보건소 정류장까지 걷기' · '시청역 8번 출구까지 걷기' · '3번 AK플라자 홍대까지 걷기'
  /// 타기: '통인시장종로구보건소에서 타기'
  String _titleOf(List<TransitStep> steps, int i) {
    final step = steps[i];
    final ride = step.ride;
    if (ride != null) return '${ride.from}에서 타기';
    var name = step.walkTo;
    if (name.isEmpty) {
      name = i == steps.length - 1 ? '$toNumber번 $toName' : '';
    } else if (i + 1 < steps.length && (steps[i + 1].ride?.isSubway ?? false) && !name.endsWith('역')) {
      name = '$name역';
    }
    if (step.exit.isNotEmpty) name = '$name ${step.exit}';
    return name.isEmpty ? '걷기' : '$name까지 걷기';
  }
}

/// 타는 곳 하나의 실시간 도착 줄
class _Live {
  final List<TransitArrival> arrivals;
  final bool loading;

  const _Live(this.arrivals) : loading = false;
  const _Live.loading()
      : arrivals = const [],
        loading = true;
  const _Live.none()
      : arrivals = const [],
        loading = false;
}

class _StepRow extends StatelessWidget {
  final TransitStep step;
  final String title;
  final bool last;
  final _Live? live;

  const _StepRow({required this.step, required this.title, required this.last, this.live});

  @override
  Widget build(BuildContext context) {
    final ride = step.ride;
    final color = ride == null ? AppColors.textTertiary : RideStyle.lineColor(ride);
    final icon = ride == null
        ? Icons.directions_walk_rounded
        : ride.isSubway
            ? Icons.directions_subway_rounded
            : Icons.directions_bus_rounded;
    final minutes = '${step.estimated ? '약 ' : ''}${step.minutes}분';
    final sub = ride == null
        ? '$minutes · ${step.meters}m'
        : '${ride.to}에서 내리기 · ${ride.stops}정거장 · $minutes';

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 32,
            child: Column(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: ride == null ? AppColors.surface : color,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 16, color: ride == null ? AppColors.textSecondary : RideStyle.lineTextColor(color)),
                ),
                if (!last)
                  Expanded(
                    child: Container(
                      width: ride == null ? 2 : 4,
                      margin: const EdgeInsets.symmetric(vertical: 2),
                      color: ride == null ? AppColors.divider : color,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 3, bottom: last ? 0 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (ride != null) ...[
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TransitLineBadge(ride),
                        if (ride.otherLines.isNotEmpty)
                          Text('또는 ${ride.otherLines.join(', ')}', style: AppText.small),
                      ],
                    ),
                    const SizedBox(height: 4),
                  ],
                  Text(title, style: AppText.bodyStrong),
                  const SizedBox(height: 2),
                  Text(sub, style: AppText.caption),
                  if (live != null) ...[
                    const SizedBox(height: 6),
                    _LiveLine(live!),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// '● 3분 후 · 2정거장 전   다음 12분 후'
class _LiveLine extends StatelessWidget {
  final _Live live;

  const _LiveLine(this.live);

  @override
  Widget build(BuildContext context) {
    if (live.loading) {
      return const Text('도착 정보 불러오는 중…', style: AppText.small);
    }
    if (live.arrivals.isEmpty) {
      return const Text('실시간 도착 정보가 없어요', style: AppText.small);
    }
    final first = live.arrivals.first;
    final second = live.arrivals.length > 1 ? live.arrivals[1] : null;
    return Wrap(
      spacing: 10,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(first.label,
                style: AppText.caption.copyWith(color: AppColors.primary, fontWeight: FontWeight.w700)),
          ],
        ),
        if (second != null) Text('다음 ${second.text}', style: AppText.small),
      ],
    );
  }
}
