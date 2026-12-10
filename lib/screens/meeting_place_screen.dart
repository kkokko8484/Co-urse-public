import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../models/models.dart';
import '../models/transport.dart';
import '../services/course_api_service.dart';
import '../services/location_service.dart';
import '../services/reach_service.dart';
import '../services/ride_leg_service.dart';
import '../widgets/course_timeline.dart';
import '../utils/kst.dart';
import '../widgets/primary_button.dart';
import '../widgets/selectable_chip.dart';
import '../widgets/soft_notice.dart';
import '../widgets/step_scaffold.dart';
import 'group_create_screen.dart';
import 'location_search_screen.dart';
import 'login_required.dart';
import 'who_with_screen.dart';

/// 두 흐름 공통 두 번째 단계: 어디서 만나요? + 어떻게 다닐까요?
/// 홈 상단 기준 위치가 미리 선택되어 있어서 대부분 버튼 한 번으로 넘어간다.
///
/// 2026-12-05 이동 방법(12/03 이동 시안 v17, docs/specs/transport_modes.md):
/// - '어떻게 다닐까요?' 걷기만·대중교통·택시·자차 중 하나 (혼자·모임 같은 자리)
/// - 걷기만: '장소 사이 걷는 시간' 10·15·20분 (전에는 첫 단계·모임 만들기에 따로 있었다)
/// - 탈것: '어디까지 갈까요?' 만나는 곳에서 20분 / 30분 안. 약속 요일·시각 기준으로 잰 동네 이름을 보여 준다.
/// - 자차 + 술집 칸: '운전하면 술은 못 마셔요' (술집은 맨 끝에 넣는다)
///
/// 2026-12-09 시안 '③ 어디서 만나요?': 탐색의 '다른 동네'에서 고른 가게([StartPlace.away])가 있으면
/// 만나는 곳 아래에 그 가게 카드(1번 칸·동네·거리)와 가는 길을 보여 준다. 걸어서 20분이 넘으면 '걷기만'을 막고
/// (기본 대중교통), '어디까지' 대신 '장소 사이 걷는 시간'을 묻는다 (탈것은 가게까지 한 번뿐, [CourseFlowData.ridesToStart])
class MeetingPlaceScreen extends StatefulWidget {
  final CourseFlowData data;
  final int stepIndex;
  final int stepTotal;

  /// 테스트용: '어디까지'를 재는 서비스 (없으면 실제 서비스)
  final ReachService? reachService;

  /// 테스트용: 고른 가게까지 가는 길을 재는 서비스 (없으면 실제 서비스)
  final RideLegService? rideLegService;

  const MeetingPlaceScreen({
    super.key,
    required this.data,
    required this.stepIndex,
    required this.stepTotal,
    this.reachService,
    this.rideLegService,
  });

  @override
  State<MeetingPlaceScreen> createState() => _MeetingPlaceScreenState();
}

class _MeetingPlaceScreenState extends State<MeetingPlaceScreen> {
  SelectedLocation? _location;

  /// 장소 검색 화면이 열려 있는 동안 (빠르게 두 번 눌러 두 번 열리지 않게)
  bool _picking = false;

  late TransportMode _mode = widget.data.transportMode;
  late int _walkMinutes = widget.data.maxWalkMinutes;
  late ReachRange _reach = widget.data.reachRange;

  late final ReachService _reachService = widget.reachService ?? ReachService();
  late final RideLegService _rideLegs = widget.rideLegService ?? RideLegService();

  /// 만나는 곳에서 고른 가게까지 가는 길 (어림값을 먼저, 잰 값이 오면 바꾼다)
  RideLegInfo? _startLeg;
  String? _startLegKey;

  /// 다른 동네에서 고른 가게 (없으면 null)
  StartPlace? get _awayStart {
    final start = widget.data.startPlace;
    return start != null && start.away && !start.isEvent ? start : null;
  }

  /// 만나는 곳에서 고른 가게까지(m)
  double? get _startMeters {
    final start = _awayStart;
    final location = _location;
    if (start == null || location == null) return null;
    return TransportRules.straightMeters(location.x, location.y, start.x, start.y);
  }

  /// 고른 가게까지 걸어서는 못 가는지 (걸어서 20분 넘게) → '걷기만'을 막는다
  bool get _startNeedsRide {
    final meters = _startMeters;
    return meters != null && TransportRules.walkMinutesFor(meters) > TransportRules.walkToStartMaxMinutes;
  }

  /// 가게까지만 탈것으로 가고 그다음은 걷는지 ('어디까지' 대신 '장소 사이 걷는 시간'을 묻는다)
  bool get _rideToStart => _mode.usesRide && _startNeedsRide;

  /// 지금 보여 주는 '어디까지' 결과. 먼저 어림값을 보여 주고, 잰 값이 오면 바꾼다.
  ReachResult? _reachResult;

  /// 그 결과의 기준 (만나는 곳 · 차/대중교통 · 약속 시각). 택시↔자차는 같은 결과를 쓴다.
  String? _reachKey;
  bool _measuring = false;

  static const List<int> _walkOptions = [10, 15, 20];

  static const List<(TransportMode, IconData)> _modes = [
    (TransportMode.walk, Icons.directions_walk_rounded),
    (TransportMode.transit, Icons.directions_subway_outlined),
    (TransportMode.taxi, Icons.local_taxi_outlined),
    (TransportMode.car, Icons.directions_car_outlined),
  ];

  /// 약속 시작 시각 (첫 단계에서 고른 날짜·시간)
  DateTime get _at {
    // 날짜를 안 골랐으면 오늘(한국 시각). 2026-12-05 기기 확인: 에뮬레이터(GMT)에서 모임은 토요일 약속인데
    // 여기만 기기 날짜(금)로 '금 저녁 6시 기준'이 나왔다 (docs/specs/time.md: 지금 시각은 Kst.now())
    final d = widget.data.date ?? Kst.now();
    return DateTime(d.year, d.month, d.day, widget.data.startTime.hour, widget.data.startTime.minute);
  }

  @override
  void initState() {
    super.initState();
    _location = widget.data.meetingLocation ??
        CourseApiServiceLocation.selectedLocation;
    // 고른 가게가 걸어가기엔 멀면 기본은 대중교통 (걷기만은 고를 수 없다)
    if (_startNeedsRide && _mode == TransportMode.walk) _mode = TransportMode.transit;
    _refreshReach();
    _refreshStartLeg();
  }

  /// 고른 가게까지 가는 길: 탈것이 필요하면 고른 이동 방법으로 잰다 (어림값을 바로, 잰 값이 오면 바꾼다)
  void _refreshStartLeg() {
    final start = _awayStart;
    final location = _location;
    if (start == null || location == null || !_rideToStart) {
      _startLeg = null;
      _startLegKey = null;
      return;
    }
    final at = _at;
    final key = '${_mode.name}|${location.x},${location.y}|${at.toIso8601String()}';
    if (key == _startLegKey) return;
    _startLegKey = key;
    final from = (location.x, location.y);
    final to = (start.x, start.y);
    _startLeg = _rideLegs.estimate(mode: _mode, from: from, to: to, departAt: at);
    _rideLegs.measure(mode: _mode, from: from, to: to, departAt: at).then((info) {
      if (mounted && _startLegKey == key) setState(() => _startLeg = info);
    }, onError: (Object e) => debugPrint('고른 가게까지 길 재기 실패: $e'));
  }

  /// 탈것을 골랐으면 '어디까지'를 계산한다: 어림값을 바로 보여 주고 API로 잰 값으로 바꾼다.
  /// 같은 기준으로 이미 쟀으면 다시 재지 않는다.
  void _refreshReach() {
    final location = _location;
    // 가게까지만 타고 가는 코스는 '어디까지'를 묻지 않는다
    if (!_mode.usesRide || location == null || _rideToStart) return;
    final at = _at;
    final avoid = widget.data.avoidLongWalk;
    final key = ReachService.keyFor(x: location.x, y: location.y, mode: _mode, at: at, avoidLongWalk: avoid);
    if (key == _reachKey) return;
    _reachKey = key;
    _reachResult = _reachService.estimate(x: location.x, y: location.y, mode: _mode, at: at, avoidLongWalk: avoid);
    _measuring = true;
    _reachService
        .reach(x: location.x, y: location.y, mode: _mode, at: at, avoidLongWalk: avoid)
        .then((result) {
      if (!mounted || _reachKey != key) return;
      setState(() {
        _reachResult = result;
        _measuring = false;
      });
    }, onError: (Object _) {
      if (!mounted || _reachKey != key) return;
      setState(() => _measuring = false);
    });
  }

  void _pickMode(TransportMode mode) {
    if (mode == _mode) return;
    if (mode == TransportMode.walk && _startNeedsRide) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('고른 가게가 멀어서 걸어서만 다닐 수는 없어요')));
      return;
    }
    setState(() {
      _mode = mode;
      _refreshReach();
      _refreshStartLeg();
    });
  }

  Future<void> _searchOtherPlace() async {
    if (_picking) return;
    _picking = true;
    final SelectedLocation? result;
    try {
      result = await Navigator.of(context).push<SelectedLocation>(
        MaterialPageRoute(
          builder: (_) => const LocationSearchScreen(),
        ),
      );
    } finally {
      _picking = false;
    }

    if (result != null && mounted) {
      setState(() {
        _location = result;
        if (_startNeedsRide && _mode == TransportMode.walk) _mode = TransportMode.transit;
        _refreshReach();
        _refreshStartLeg();
      });
      // 홈·탐색에 정해진 위치가 없으면("어디에서 만날까요?") 여기서 고른 곳을 기준 위치로도 쓴다.
      // 이미 정해진 위치가 있으면 이번 약속 장소만 바꾸고 기준 위치는 그대로 둔다.
      if (!CourseApiServiceLocation.hasLocation) {
        // 2026-11-24 버그 점검 M29: 직접 고른 위치라고 표시해서, 늦게 온 GPS 위치가 덮지 않게 한다.
        LocationService.userPickedLocation = true;
        CourseApiServiceLocation.setLocation(result);
        // 로그인 안 된 상태의 위치는 다음 실행 때까지 남기지 않는다.
        if (isMemberLoggedIn) LocationService().saveLocation(result);
      }
    }
  }

  Future<void> _next() async {
    widget.data
      ..meetingLocation = _location
      ..transportMode = _mode
      ..maxWalkMinutes = _walkMinutes
      ..reachRange = _reach;

    final nextStep = widget.stepIndex + 1;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => widget.data.mode == FlowMode.solo
            ? WhoWithScreen(
                data: widget.data,
                stepIndex: nextStep,
                stepTotal: widget.stepTotal,
              )
            : GroupCreateScreen(
                data: widget.data,
                stepIndex: nextStep,
                stepTotal: widget.stepTotal,
              ),
      ),
    );
    // 다음 단계에서 이동 방법을 바꿨으면(모임 6명+ 자차 → [택시로 바꾸기]) 돌아왔을 때 그 값을 보여 준다.
    // (2026-12-05 기기 확인: 택시로 바꾸고 돌아오면 여기는 자차로 남아 있어서, 다시 넘어가면 자차로 되돌아갔다)
    if (!mounted || widget.data.transportMode == _mode) return;
    setState(() {
      _mode = widget.data.transportMode;
      _refreshReach();
      _refreshStartLeg();
    });
  }

  /// 이동 방법 아래 한 줄 설명
  String get _modeCaption => _rideToStart
      ? '가게가 멀어서 가게까지는 ${switch (_mode) {
          TransportMode.taxi => '택시로',
          TransportMode.car => '차로',
          _ => '대중교통으로',
        }} 가고, 그다음부터는 걸어서 다녀요'
      : _modeCaptionOf(_mode);

  static String _modeCaptionOf(TransportMode mode) => switch (mode) {
        TransportMode.walk => '만나는 곳 근처를 걸어서만 다녀요',
        TransportMode.transit => '가까운 곳은 걷고, 먼 곳만 한 번 타고 가요',
        TransportMode.taxi => '가까운 곳은 걷고, 먼 곳만 택시로 한 번 옮겨요',
        TransportMode.car => '가까운 곳은 걷고, 먼 곳만 차로 옮겨요 · 주차장도 같이 찾아요',
      };

  static const TextStyle _sectionTitle = AppText.headline;
  static final TextStyle _note = AppText.small.copyWith(color: AppColors.textSecondary, height: 1.45);

  /// 띄어쓰기에서만 줄을 바꾼다 (한 낱말이 갈라져 '요' 한 글자만 다음 줄로 넘어가지 않게). 글자 사이에 보이지 않는 이음표(U+2060)
  static String _keepWords(String text) => [
        for (final word in text.split(' ')) word.split('').join('\u2060'),
      ].join(' ');

  @override
  Widget build(BuildContext context) {
    final location = _location;

    return StepScaffold(
      title: '약속 정보',
      stepIndex: widget.stepIndex,
      stepTotal: widget.stepTotal,
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),
            const Text(
              '어디서 만나요?',
              style: AppText.title1,
            ),
            const SizedBox(height: 6),
            Text(
              _awayStart != null ? '만난 다음 고른 가게로 함께 가요' : '만날 장소 주변으로 코스를 찾아드려요!',
              style: AppText.label,
            ),
            const SizedBox(height: 20),
            // 2026-11-25 사용 테스트 S10: 위치 상자를 눌러도 장소 검색이 열린다.
            Material(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              child: InkWell(
                onTap: _searchOtherPlace,
                borderRadius: BorderRadius.circular(AppRadius.lg),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.location_on,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: location == null
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '아직 위치가 설정되지 않았어요',
                                    style: AppText.bodyStrong.copyWith(color: AppColors.textSecondary),
                                  ),
                                  const SizedBox(height: 2),
                                  const Text(
                                    '눌러서 만날 장소를 골라 주세요',
                                    style: AppText.caption,
                                  ),
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    location.displayName,
                                    style: AppText.headline,
                                  ),
                                  if (location.address.isNotEmpty &&
                                      location.address != location.displayName) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      location.address,
                                      style: AppText.label,
                                    ),
                                  ],
                                ],
                              ),
                      ),
                      // S10: 위치가 없으면 누를 수 있는 상자로 보이게
                      if (location == null)
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: AppColors.textTertiary,
                        ),
                    ],
                  ),
                ),
              ),
            ),
            // S10: 위치가 없을 때는 아래 큰 버튼이 '장소 선택하기'라서 작은 버튼은 위치가 있을 때만 둔다.
            if (location != null) ...[
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _searchOtherPlace,
                  // 고른 가게 카드가 바로 아래 있으면 회색 (주황 글자가 카드 위 '1번 식사'와 겹쳐 보이지 않게, 2026-12-09 시안 '③')
                  style: _awayStart == null ? null : TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
                  child: const Text(
                    '다른 장소 선택 >',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
            // 다른 동네에서 고른 가게: 1번 칸·동네·거리와 가는 길
            if (_awayStart case final start? when location != null) ...[
              const SizedBox(height: 2),
              _StartStoreCard(
                start: start,
                meters: _startMeters ?? 0,
                needsRide: _startNeedsRide,
                leg: _startLeg,
              ),
            ],
            const SizedBox(height: 18),
            // ── 어떻게 다닐까요? ──
            const Text('어떻게 다닐까요?', style: _sectionTitle),
            const SizedBox(height: 10),
            Row(
              children: [
                for (var i = 0; i < _modes.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: _ModeChip(
                      icon: _modes[i].$2,
                      label: _modes[i].$1.label,
                      selected: _mode == _modes[i].$1,
                      enabled: !(_modes[i].$1 == TransportMode.walk && _startNeedsRide),
                      onTap: () => _pickMode(_modes[i].$1),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            // 다른 동네 가게까지 타고 가는 긴 안내만 낱말 단위로 줄을 바꾼다 (다른 안내는 한 줄이라 그대로)
            Text(_rideToStart ? _keepWords(_modeCaption) : _modeCaption, style: _note),
            // 자차인데 술집 칸이 있으면: 술은 못 마신다 (술집은 맨 끝에 넣는다)
            if (_mode == TransportMode.car && widget.data.wantsBar) ...[
              const SizedBox(height: 10),
              const SoftNotice(
                title: '운전하면 술은 못 마셔요',
                body: '코스에 술집이 있어서 맨 끝에 넣을게요. 끝나고는 대리운전이나 택시가 필요해요.',
              ),
            ],
            const SizedBox(height: 22),
            if (_mode.usesRide && !_rideToStart) ..._reachSection() else ..._walkSection(),
            const SizedBox(height: 16),
          ],
        ),
      ),
      // S10: 위치가 없으면 비활성 '여기서 만나요' 대신 장소 검색을 여는 '장소 선택하기'
      bottomButton: location == null
          ? PrimaryButton(
              label: '장소 선택하기',
              onPressed: _searchOtherPlace,
            )
          : PrimaryButton(
              label: '여기서 만나요',
              onPressed: _next,
            ),
    );
  }

  /// 걷기만: 장소 사이 걷는 시간 (10·15·20분)
  List<Widget> _walkSection() => [
        const Text('장소 사이 걷는 시간', style: _sectionTitle),
        const SizedBox(height: 10),
        Row(
          children: [
            for (var i = 0; i < _walkOptions.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: SelectableChip(
                    label: '${_walkOptions[i]}분 이내',
                    selected: _walkMinutes == _walkOptions[i],
                    onTap: () => setState(() => _walkMinutes = _walkOptions[i]),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Text(
          _rideToStart ? '가게 근처 장소끼리 이 시간 안에서 걸어서 이어요' : '코스 장소끼리 이 시간 안에서 걸어서 이어요',
          style: _note,
        ),
      ];

  /// 탈것: 어디까지 갈까요? (만나는 곳에서 20분 / 30분 안)
  List<Widget> _reachSection() {
    final result = _reachResult;
    final weekendNoon = result != null && _mode.onRoad && result.band == TimeBand.weekdayRush && _location != null
        ? _reachService.estimate(
            x: _location!.x,
            y: _location!.y,
            mode: _mode,
            at: ReachLabels.weekendNoonOf(_at),
            avoidLongWalk: widget.data.avoidLongWalk,
          )
        : null;
    return [
      Row(
        children: [
          const Expanded(child: Text('어디까지 갈까요?', style: _sectionTitle)),
          _BasisChip(label: '${ReachLabels.when(_at)} 기준', measuring: _measuring),
        ],
      ),
      const SizedBox(height: 10),
      for (final range in ReachRange.values) ...[
        if (range != ReachRange.values.first) const SizedBox(height: 8),
        _ReachCard(
          title: range.label,
          subtitle: result == null
              ? '만날 장소를 고르면 보여 드려요'
              : range == ReachRange.within20
                  ? result.nearLabel()
                  : result.farLabel(),
          selected: _reach == range,
          onTap: () => setState(() => _reach = range),
        ),
      ],
      if (result != null) ...[
        const SizedBox(height: 10),
        Text(ReachLabels.caption(result, mode: _mode, weekendNoon: weekendNoon), style: _note),
      ],
    ];
  }
}

/// '어떻게 다닐까요?' 칸: 아이콘 위, 이름 아래 (시안: 높이 66, 모서리 16)
/// [enabled]가 false면 흐리게 (고른 가게가 멀어서 '걷기만'을 못 고를 때, 2026-12-09)
class _ModeChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _ModeChip({
    required this.icon,
    required this.label,
    required this.selected,
    this.enabled = true,
    required this.onTap,
  });

  static const _radius = BorderRadius.all(Radius.circular(AppRadius.lg));

  @override
  Widget build(BuildContext context) {
    if (!enabled) {
      return Semantics(
        button: true,
        enabled: false,
        child: Material(
          color: AppColors.surface,
          shape: const RoundedRectangleBorder(
            borderRadius: _radius,
            side: BorderSide(color: AppColors.dividerSoft),
          ),
          child: InkWell(
            onTap: onTap,
            customBorder: const RoundedRectangleBorder(borderRadius: _radius),
            child: SizedBox(
              height: 66,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 22, color: const Color(0xFFC9CED4)),
                  const SizedBox(height: 5),
                  Text(
                    label,
                    maxLines: 1,
                    style: const TextStyle(fontSize: 14, height: 1.2, fontWeight: FontWeight.w500, color: AppColors.textTertiary),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? AppColors.primarySoft : AppColors.background,
        shape: RoundedRectangleBorder(
          borderRadius: _radius,
          side: BorderSide(color: selected ? AppColors.primary : AppColors.divider),
        ),
        child: InkWell(
          onTap: onTap,
          customBorder: const RoundedRectangleBorder(borderRadius: _radius),
          child: SizedBox(
            height: 66,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 22, color: selected ? AppColors.primaryDark : AppColors.textSecondary),
                const SizedBox(height: 5),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.2,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? AppColors.primaryText : AppColors.textPrimary,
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

/// '어디까지 갈까요?' 고르기 카드: 동그라미 + 제목(20분 안) + 갈 수 있는 동네
class _ReachCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  const _ReachCard({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  static const _radius = BorderRadius.all(Radius.circular(AppRadius.lg));
  static const _dimBorder = Color(0xFFD1D6DB);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      child: Material(
        color: selected ? AppColors.primarySoft : AppColors.background,
        shape: RoundedRectangleBorder(
          borderRadius: _radius,
          side: BorderSide(color: selected ? AppColors.primary : AppColors.divider),
        ),
        child: InkWell(
          onTap: onTap,
          customBorder: const RoundedRectangleBorder(borderRadius: _radius),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.background,
                      border: Border.all(
                        color: selected ? AppColors.primary : _dimBorder,
                        width: selected ? 6 : 2,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.3,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                          color: selected ? AppColors.primaryText : AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(subtitle, style: AppText.caption),
                    ],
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

/// '어디까지' 제목 옆: 토 낮 12시 기준 (재는 동안 시계 대신 작은 원)
class _BasisChip extends StatelessWidget {
  final String label;
  final bool measuring;

  const _BasisChip({required this.label, required this.measuring});

  static const _text = Color(0xFF4E5968);

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: const BoxDecoration(
        color: AppColors.dividerSoft,
        borderRadius: BorderRadius.all(Radius.circular(999)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (measuring)
            const SizedBox(
              width: 11,
              height: 11,
              child: CircularProgressIndicator(strokeWidth: 1.6, color: _text),
            )
          else
            const Icon(Icons.schedule_rounded, size: 13, color: _text),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(fontSize: 12, height: 1.2, fontWeight: FontWeight.w600, color: _text),
          ),
        ],
      ),
    );
  }
}

/// 다른 동네에서 고른 가게 카드 (2026-12-09 시안 '③ 어디서 만나요?'): 칸 아이콘 · '1번 식사 · 고른 가게' · 이름 ·
/// '영등포구 대림동 · 여기서 11.3km', 얇은 선 아래 가는 길 ('대중교통 53분 [종로05][171][2호선] · 1,650원' /
/// '배화여중고 → 대림(구로구청) · 갈아타기 2번'). 걸어서 갈 만하면 '걸어서 N분'.
class _StartStoreCard extends StatelessWidget {
  final StartPlace start;
  final double meters;
  final bool needsRide;
  final RideLegInfo? leg;

  const _StartStoreCard({required this.start, required this.meters, required this.needsRide, required this.leg});

  /// 칸별 아이콘·글자색·바탕 (탐색 검색 목록과 같은 색)
  static (IconData, Color, Color) _look(String slot) => switch (slot) {
        '카페' => (Icons.local_cafe_outlined, const Color(0xFFC98B4A), const Color(0xFFFFF1CC)),
        '술집' => (Icons.local_bar_outlined, const Color(0xFF5B63C9), const Color(0xFFE6E8FA)),
        '식사' => (Icons.restaurant, const Color(0xFFE8734A), const Color(0xFFFFE3D6)),
        _ => (Icons.place_outlined, const Color(0xFF4A7BC9), const Color(0xFFE6EEFA)),
      };

  @override
  Widget build(BuildContext context) {
    final slot = CourseApiService.slotForStart(start);
    final (icon, color, tile) = _look(slot);
    final parts = start.addressName.split(' ').where((s) => s.isNotEmpty).toList();
    final area = parts.length >= 3 ? '${parts[1]} ${parts[2]}' : '';
    final distance = meters < 1000 ? '${meters.round()}m' : '${(meters / 1000).toStringAsFixed(1)}km';
    final leg = this.leg;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.divider),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: tile, borderRadius: BorderRadius.circular(AppRadius.md)),
                child: Icon(icon, size: 20, color: color),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '1번 $slot · 고른 ${slot == '활동' ? '곳' : '가게'}',
                      style: AppText.small.copyWith(fontWeight: FontWeight.w600, color: AppColors.primaryText),
                    ),
                    Text(start.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.bodyStrong),
                    Text(
                      [area, '여기서 $distance'].where((s) => s.isNotEmpty).join(' · '),
                      style: AppText.caption,
                    ),
                  ],
                ),
              ),
            ],
          ),
          Container(height: 1, color: AppColors.dividerSoft, margin: const EdgeInsets.fromLTRB(0, 12, 0, 10)),
          if (needsRide && leg != null)
            RideLines(info: leg, toNumber: 1, startLeg: true)
          else
            Row(
              children: [
                const Padding(
                  padding: EdgeInsets.only(right: 5),
                  child: Icon(Icons.directions_walk_rounded, size: 15, color: AppColors.textPrimary),
                ),
                Text(
                  '걸어서 ${TransportRules.walkMinutesFor(meters)}분',
                  style: const TextStyle(fontSize: 13, height: 1.45, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
