import 'dart:async';
import '../app_colors.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../services/compass_service.dart';
import '../services/location_service.dart';
import '../services/tmap_service.dart';
import '../utils/kst.dart';
import '../web/web_bridge.dart' show AboveFrame, requestCompassPermission;
import '../widgets/primary_button.dart';
import '../widgets/tmap_navigation_map.dart';
import '../widgets/tmap_route_map.dart';
import 'location_search_screen.dart';

/// 도보 안내에 쓰는 코스 장소 하나
class WalkNavStop {
  final int number; // 지도 핀 번호 (1, 2, 3 ...)
  final String name;
  final String category;
  final double lat;
  final double lng;

  const WalkNavStop({
    required this.number,
    required this.name,
    required this.category,
    required this.lat,
    required this.lng,
  });
}

/// 걸어서 안내하는 마지막 장소 다음이 탈것 구간일 때, 도착하면 보여 줄 다음 이동 (2026-12-07).
/// 예: 2번 카페 도착 → '다음은 대중교통 31분 · 3번 ○○까지' + [카카오맵 길찾기]
class WalkNavOnward {
  /// '대중교통 31분' · '택시 13분 · 약 6,800원' · '차로 28분 · 6.4km'
  final String headline;

  /// 어디까지 (예: '3번 홍대 쇼핑거리까지 · 7016 → 2호선')
  final String detail;

  /// 아이콘 (지하철·버스·택시·차)
  final IconData icon;

  /// 버튼 글자 (예: '카카오맵 길찾기', '카카오 T')
  final String buttonLabel;

  /// 버튼을 누르면 (다른 앱 열기)
  final VoidCallback onOpen;

  /// 대중교통 타는 법 아래 창 열기 ([context]: 도보 안내 화면). 단계를 모르면 null → [onOpen]만
  final void Function(BuildContext context)? onShowSteps;

  /// 탈것으로 갈 다음 장소 (지도에 회색 핀, 진행 줄 끝에 회색 동그라미)
  final WalkNavStop stop;

  /// 그 장소까지 탈것으로 가는 길 (경도, 위도). 비어 있으면 지도에 직선
  final List<(double, double)> path;

  const WalkNavOnward({
    required this.headline,
    required this.detail,
    required this.icon,
    required this.buttonLabel,
    required this.onOpen,
    this.onShowSteps,
    required this.stop,
    this.path = const [],
  });
}

enum _NavPhase { choosing, loading, navigating, arrived, error }

/// 도보 안내 도착 판정. 실제 GPS 위치로만 판정한다. (출발점 좌표로는 판정하지 않는다)
/// - GPS 정확도 [accuracy](m)가 35m 안일 때만 본다. (0은 정확도를 알려 주지 않는 기기라 그대로 믿는다)
/// - 장소까지 직선 [straightMeters]가 30m 안이거나,
///   경로 위([offRouteMeters] 40m 안)에서 남은 경로 [remainingMeters]가 15m 안이면 도착이다.
// 2026-11-24 버그 점검 M26·L21: 정확도를 보지 않았고, 큰 장소는 핀이 입구에서 멀어 도착 처리가 안 될 수 있었다.
@visibleForTesting
bool isWalkArrival({
  required double accuracy,
  required double straightMeters,
  double? remainingMeters,
  double? offRouteMeters,
}) {
  if (accuracy > _WalkNavigationScreenState._accurateMeters) return false;
  if (straightMeters <= _WalkNavigationScreenState._arriveMeters) return true;
  return remainingMeters != null &&
      remainingMeters <= _WalkNavigationScreenState._arriveRemainingMeters &&
      (offRouteMeters ?? double.infinity) <= _WalkNavigationScreenState._offRouteMeters;
}

/// 코스 장소 중 원하는 곳을 골라 그곳까지 걸어가는 길을 안내하는 화면.
///
/// - 지도 핀이나 하단 장소 칩을 누르면 미리보기가 뜨고, [길안내] 를 눌러야 안내가 시작됩니다.
///   (순서·시간은 강제하지 않습니다)
/// - 안내 중에는 위치가 바뀔 때마다 다음 안내 지점까지 남은 거리와 안내 문구를 갱신합니다.
/// - 경로에서 많이 벗어나면 경로를 다시 찾고, 장소 근처에 오면 도착으로 처리합니다.
/// - 앱이 화면에 떠 있을 때만 동작합니다. (백그라운드 안내는 지원하지 않음)
class WalkNavigationScreen extends StatefulWidget {
  final List<WalkNavStop> stops;

  /// 이 일정의 만날 장소. 있으면 출발점 기본값으로 씁니다.
  final SelectedLocation? meetingLocation;

  /// 장소끼리 잇는 전체 코스 경로 (구간별, (경도, 위도)). 지도에 연하게 깔립니다.
  final List<List<(double, double)>> courseLines;

  /// 장소에 도착했을 때 (일정 상세가 다녀온 기록에 도착 시각을 적는다, 2026-12-03)
  final void Function(WalkNavStop stop)? onArrived;

  /// 마지막 장소([stops]의 끝) 다음이 탈것 구간이면 그 안내. 마지막 장소에 도착하면 보여 준다.
  final WalkNavOnward? onward;

  const WalkNavigationScreen({
    super.key,
    required this.stops,
    this.meetingLocation,
    this.courseLines = const [],
    this.onArrived,
    this.onward,
  });

  @override
  State<WalkNavigationScreen> createState() => _WalkNavigationScreenState();
}

class _WalkNavigationScreenState extends State<WalkNavigationScreen> {
  static const _primary = AppColors.primary;
  static const _text = AppColors.textPrimary;
  static const _secondaryText = AppColors.textSecondary;
  static const _guideBlue = Color(0xFF2F6BFF); // 내 위치(지도 화살표·다시 가운데 버튼)

  /// 지도 위에 떠 있는 카드·버튼 그림자 (넓고 옅게)
  static const List<BoxShadow> _floatingShadow = [
    BoxShadow(color: Color(0x14000000), blurRadius: 20, offset: Offset(0, 6)),
    BoxShadow(color: Color(0x0A000000), blurRadius: 4, offset: Offset(0, 1)),
  ];

  // 판정 기준 (도보 GPS 오차 10~20m 를 감안한 값)
  static const _arriveMeters = 30.0; // 장소까지 이 거리 안이면 도착
  static const _guideReachedMeters = 15.0; // 안내 지점까지 이 거리 안이면 다음 안내로
  static const _offRouteMeters = 40.0; // 경로 선에서 이만큼 벗어나면 이탈
  static const _maxWalkMeters = 20000.0; // 이보다 멀면 도보 안내를 하지 않음
  static const _rerouteInterval =
      Duration(seconds: 20); // 재탐색 최소 간격 (API 호출 수 제한)
  static const _metersPerMinute = 4000 / 60; // 평균 보행 속도 4km/h
  static const _routeFactor = 1.3; // 직선거리 → 실제 걷는 거리 보정 (미리보기 추정용)
  static const _accurateMeters = 35.0; // GPS 정확도가 이 안일 때만 도착으로 판정
  static const _arriveRemainingMeters = 15.0; // 남은 경로가 이 안이면 도착 (큰 장소는 핀이 입구에서 멂)
  static const _waitLimit = Duration(seconds: 15); // 위치·경로를 이보다 오래 기다리면 오류 카드

  final TmapService _tmap = TmapService();
  final LocationService _locationService = LocationService();
  final TmapNavigationMapController _map = TmapNavigationMapController();

  StreamSubscription<Position>? _positionSub;
  Position? _position;

  // 내 위치 화살표 방향: 나침반(서 있어도 보는 쪽) → 없으면 걷는 중의 GPS 진행 방향
  final CompassService _compass = CompassService();
  StreamSubscription<double>? _compassSub;
  double? _compassHeading;
  DateTime _compassAt = DateTime.fromMillisecondsSinceEpoch(0);
  double? _gpsHeading;
  double? _sentHeading; // 지도에 마지막으로 보낸 방향
  DateTime _headingSentAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 출발점. 기본값은 홈에서 고른 기준 위치이고, 화면에서 바꿀 수 있습니다.
  /// null 이면 현재 GPS 위치에서 출발합니다.
  SelectedLocation? _start;

  /// 출발점에서 시작한 경로에 아직 GPS 위치가 올라오지 않았으면 false.
  /// 그동안은 첫 안내만 보여주고, 경로 위에 올라오면 실제 위치로 안내를 진행합니다.
  bool _joined = true;

  _NavPhase _phase = _NavPhase.choosing;
  String _errorMessage = '';
  int? _selected; // 미리보기로 고른 장소 index ([길안내] 전)
  int? _target; // 지금 안내 중인 장소 index
  final Set<int> _visited = {}; // 도착한 장소 index

  // 현재 구간 경로
  List<(double, double)> _path = []; // (경도, 위도)
  List<double> _remainingFrom = []; // path[i] 부터 끝까지 남은 거리
  List<TmapGuidePoint> _guides = [];
  int _guideIndex = 0; // 다음에 도달할 안내 지점
  bool _loadingRoute = false;
  int _routeRequest = 0; // 장소를 빠르게 바꿔 눌러도 마지막 요청만 반영하기 위한 번호

  // 진행 상황 (화면 표시용)
  double _distanceToGuide = 0;
  double _remainingMeters = 0;
  bool _following = true;

  // 경로 이탈 판정
  int _offRouteCount = 0;
  DateTime _lastRouteAt = DateTime.fromMillisecondsSinceEpoch(0);

  // 2026-11-24 버그 점검 M27: 위치·경로를 기다리는 동그라미가 끝없이 돌았다.
  // 기다리는 상태가 [_waitLimit]보다 길면 오류 카드와 [다시 시도]를 보여 준다.
  Timer? _waitTimer;
  Object? _waitKey; // 지금 시간을 재는 기다림 (단계·장소·출발점이 바뀌면 새로 잰다)
  bool _locationTimedOut = false; // 현재 위치를 기다리다 시간 제한에 걸림 (위치가 오면 이어서 진행)

  WalkNavStop? get _targetStop =>
      _target == null ? null : widget.stops[_target!];

  int? get _firstUnvisited {
    for (var i = 0; i < widget.stops.length; i++) {
      if (!_visited.contains(i)) return i;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _selected = 0;
    // 나침반 방향은 세로 화면 기준이라 길 안내 중에는 세로로 고정합니다. (나갈 때 되돌림)
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    // 지도 위젯이 만들어진 뒤에 핀 상태를 보냅니다.
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncPins());
    _startCompass();
    _init();
  }

  /// 출발점 기본값: 이 일정의 만날 장소 → (코스 근처라면) 홈 기준 위치 → 없으면 GPS.
  /// 홈 기준 위치가 코스와 동떨어져 있으면(예: 하안동 vs 경복궁 코스) 쓰지 않습니다.
  Future<void> _init() async {
    var saved = widget.meetingLocation;
    if (saved == null) {
      final home = await _locationService.loadSavedLocation();
      if (home != null && _nearCourse(home)) saved = home;
    }
    if (!mounted) return;
    if (saved != null) {
      setState(() {
        _start = saved;
        _following = false;
      });
      _map.setStart(saved.y, saved.x);
      _map.focusPoint(saved.y, saved.x);
    }
    await _startLocation();
  }

  @override
  void dispose() {
    _waitTimer?.cancel();
    _positionSub?.cancel();
    _compassSub?.cancel();
    SystemChrome.setPreferredOrientations(const []); // 기기 기본값으로
    super.dispose();
  }

  // ── 내 위치 방향 ─────────────────────────────────────────

  void _startCompass() {
    _compassSub = _compass.headings().listen(
      (heading) {
        _compassHeading = heading;
        _compassAt = DateTime.now();
        _sendHeading(heading);
      },
      onError: (Object e) => debugPrint('도보 안내: 나침반을 쓸 수 없어요 ($e)'),
    );
  }

  /// 지금 보여 줄 방향. 나침반 값이 최근 것이면 나침반, 아니면 GPS 진행 방향, 둘 다 없으면 null(파란 점).
  double? get _heading {
    final compassFresh =
        DateTime.now().difference(_compassAt) < const Duration(milliseconds: 1500);
    return compassFresh ? _compassHeading : _gpsHeading;
  }

  /// 방향을 지도에 보냅니다. 나침반은 1초에 열 번 넘게 바뀌므로 2도 넘게 바뀌었을 때만, 0.08초에 한 번까지.
  void _sendHeading(double? heading) {
    final last = _sentHeading;
    if (heading != null && last != null) {
      if (CompassService.difference(heading, last) < 2) return;
      if (DateTime.now().difference(_headingSentAt) < const Duration(milliseconds: 80)) return;
    } else if (heading == null && last == null) {
      return;
    }
    _sentHeading = heading;
    _headingSentAt = DateTime.now();
    _map.setHeading(heading);
  }

  Future<void> _startLocation() async {
    try {
      await _locationService.ensurePermission();
    } on LocationException catch (e) {
      // 출발점이 있으면 GPS 없이도 경로는 볼 수 있으므로 오류 화면을 띄우지 않습니다.
      if (_start == null) {
        _showError(e.message);
      } else {
        debugPrint('도보 안내: 위치 권한 없음 (${e.message})');
      }
      return;
    } catch (e) {
      // 권한 요청이 겹치는 등 예상 못 한 실패 (M27: 조용히 멈추지 않게 안내한다)
      debugPrint('도보 안내: 위치 권한 확인 실패 ($e)');
      if (_start == null) _showError('현재 위치를 가져오지 못했어요.\n잠시 후 다시 시도해 주세요.');
      return;
    }
    if (!mounted) return;

    await _positionSub?.cancel();
    _positionSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 3,
      ),
    ).listen(
      _onPosition,
      onError: (Object e) {
        debugPrint('도보 안내 위치 받기 실패: $e');
        // GPS를 끄는 등으로 끊긴 구독은 버려서 [다시 시도]·[내 위치로]가 새로 시작하게 한다. (M27)
        _positionSub?.cancel();
        _positionSub = null;
        _showError('현재 위치를 가져오지 못했어요. 잠시 후 다시 시도해 주세요.');
      },
    );
  }

  void _showError(String message) {
    if (!mounted) return;
    _locationTimedOut = false;
    setState(() {
      _phase = _NavPhase.error;
      _errorMessage = message;
    });
  }

  /// 오류 카드의 [다시 시도]. 안내 중이던 장소가 있으면 그 경로를 다시 찾습니다.
  Future<void> _retry() async {
    _locationTimedOut = false;
    setState(() =>
        _phase = _target == null ? _NavPhase.choosing : _NavPhase.loading);
    if (_positionSub == null) await _startLocation();
    if (!mounted) return;
    final origin = _origin;
    if (_target != null && origin != null) _loadRoute(origin.$1, origin.$2);
  }

  /// 지금 위치나 경로를 기다리는 중인지 (위 카드에 돌아가는 동그라미가 보이는 상태)
  bool get _waiting =>
      _phase == _NavPhase.loading ||
      (_phase == _NavPhase.choosing && _position == null && _start == null);

  /// 기다리는 상태면 시간 제한을 걸고, 아니면 푼다. 화면을 그릴 때마다 확인한다. (M27)
  void _watchWaiting() {
    final key = _waiting ? (_phase, _target, _start) : null;
    if (key == _waitKey) return;
    _waitKey = key;
    _waitTimer?.cancel();
    _waitTimer = key == null ? null : Timer(_waitLimit, _onWaitTimeout);
  }

  void _onWaitTimeout() {
    _waitTimer = null;
    _waitKey = null;
    if (!mounted || !_waiting) return;
    final noLocation = _start == null && _position == null;
    _routeRequest++; // 늦게 온 경로 결과는 버립니다.
    _loadingRoute = false;
    _showError(noLocation
        ? '현재 위치를 찾지 못했어요.\n잠시 후 다시 시도해 주세요.'
        : '경로를 불러오지 못했어요.\n인터넷 연결을 확인하고 다시 시도해 주세요.');
    _locationTimedOut = noLocation;
  }

  /// 코스 장소 중 하나라도 3km 안에 있으면 코스 근처로 봅니다.
  bool _nearCourse(SelectedLocation location) {
    return widget.stops
        .any((s) => _meters(location.y, location.x, s.lat, s.lng) <= 3000);
  }

  /// 경로를 찾을 때 출발하는 좌표 (위도, 경도). 출발점이 없으면 현재 GPS 위치.
  (double, double)? get _origin {
    final start = _start;
    if (start != null) return (start.y, start.x);
    final p = _position;
    return p == null ? null : (p.latitude, p.longitude);
  }

  void _onPosition(Position position) {
    final isFirst = _position == null;
    _position = position;
    // GPS 진행 방향은 걷는 중일 때만 믿을 수 있습니다. (나침반이 없는 기기용)
    _gpsHeading =
        position.speed > 0.5 && position.heading >= 0 ? position.heading : null;
    final heading = _heading;
    _map.updateMe(position.latitude, position.longitude, heading);
    _sentHeading = heading;
    _headingSentAt = DateTime.now();

    if (_phase == _NavPhase.loading &&
        _path.isEmpty &&
        !_loadingRoute &&
        _start == null) {
      _loadRoute(position.latitude, position.longitude);
    } else if (_phase == _NavPhase.navigating) {
      _updateProgress(position);
    } else if (isFirst && _locationTimedOut && _phase == _NavPhase.error) {
      // 위치를 기다리다 시간 제한에 걸린 뒤에 위치가 들어왔으면 이어서 진행합니다. (M27)
      _retry();
    } else if (isFirst && mounted) {
      setState(() {}); // 미리보기의 예상 도보 시간을 표시하기 위해
    }
  }

  // ── 장소 고르기 ─────────────────────────────────────────

  /// 핀이나 칩으로 장소를 골랐을 때. 바로 안내하지 않고 미리보기만 띄웁니다.
  void _select(int index) {
    final navigatingHere =
        (_phase == _NavPhase.navigating || _phase == _NavPhase.loading) &&
            _target == index;
    setState(() {
      _selected = navigatingHere ? null : index;
      if (_phase == _NavPhase.arrived || _phase == _NavPhase.error) {
        _phase = _NavPhase.choosing;
      }
      _following = false;
    });
    _map.focusStop(widget.stops[index].number);
    _syncPins();
  }

  void _selectByNumber(int number) {
    final index = widget.stops.indexWhere((s) => s.number == number);
    if (index >= 0) _select(index);
  }

  /// 미리보기의 [길안내].
  void _startGuide() {
    final index = _selected;
    if (index == null) return;
    // 웹(아이폰 사파리): 내 방향 권한을 아직 못 받았으면 [길안내]를 누른 지금 묻는다 (이미 정했으면 창이 다시 뜨지 않는다)
    requestCompassPermission();
    final followGps = _start == null;
    _map.setRoute(const []);
    _map.setFollow(followGps);
    setState(() {
      _target = index;
      _selected = null;
      _phase = _NavPhase.loading;
      _path = [];
      _guides = [];
      _following = followGps;
    });
    _syncPins();
    final origin = _origin;
    if (origin != null) {
      _loadRoute(origin.$1, origin.$2);
    } else if (_positionSub == null) {
      // 2026-11-24 버그 점검 M27: 위치 구독이 없으면(권한 거부·GPS 꺼짐) 다시 시작하고, 안 되면 오류 카드를 띄운다.
      _startLocation();
    }
  }

  void _syncPins() {
    final highlight = _selected ?? _target;
    _map.setStopStates(
      selected: highlight == null ? null : widget.stops[highlight].number,
      visited: {for (final i in _visited) widget.stops[i].number},
    );
  }

  // ── 경로 안내 ───────────────────────────────────────────

  /// ([fromLat], [fromLng]) 에서 [_targetStop] 까지의 도보 경로를 받아옵니다.
  /// 출발점([_start])이 있으면 그 좌표, 없으면 현재 GPS 좌표가 들어옵니다.
  Future<void> _loadRoute(double fromLat, double fromLng) async {
    final stop = _targetStop;
    if (stop == null) return;
    final request = ++_routeRequest;
    _loadingRoute = true;
    _lastRouteAt = DateTime.now();
    final fromStart = _start != null;
    final fromLabel = fromStart ? '출발 위치(${_start!.displayName})' : '현재 위치';

    final straight = _meters(fromLat, fromLng, stop.lat, stop.lng);
    // 2026-11-24 버그 점검 M26: 출발점(만날 곳) 좌표로 '도착'을 판정해서, 만날 곳이 1번 장소인 코스는
    // [길안내]를 누르자마자 도착이 됐다. 도착은 실제 GPS 위치로만 판정한다.
    final nearby = straight <= _arriveMeters;
    if (nearby && fromStart) {
      // 출발점이 목적지 바로 앞이면 출발점을 지우고 GPS 위치에서 경로를 찾는다. (위치가 아직 없으면 들어올 때)
      _loadingRoute = false;
      _useGps();
      return;
    }
    if (nearby &&
        isWalkArrival(
            accuracy: _position?.accuracy ?? double.infinity,
            straightMeters: straight)) {
      _loadingRoute = false;
      _arrive();
      return;
    }

    // 걸어갈 수 없을 만큼 멀면 TMAP 이 경로 없이 204 를 돌려주므로 미리 알려줍니다.
    // (에뮬레이터 기본 위치는 미국이라 자주 걸림)
    if (straight > _maxWalkMeters) {
      _loadingRoute = false;
      debugPrint('도보 안내: $fromLabel ($fromLat, $fromLng) 가 '
          '${stop.name} 에서 ${(straight / 1000).toStringAsFixed(1)}km 떨어져 있습니다.');
      _showError('$fromLabel가 ${stop.name}에서 ${_formatMeters(straight)} 떨어져 있어 '
          '도보 안내를 할 수 없어요.\n출발 위치를 장소 근처로 바꿔주세요.');
      return;
    }

    // GPS로는 목적지 바로 앞인데 정확도가 낮으면 아직 도착으로 보지 않습니다. (L21)
    // 경로는 목적지까지 직선으로 두고, 정확한 위치가 오면 _updateProgress 가 도착 처리합니다.
    final route = nearby
        ? TmapWalkRoute(
            distanceMeters: straight.round(),
            durationSeconds: 0,
            path: [(fromLng, fromLat), (stop.lng, stop.lat)],
          )
        : await _tmap
            .pedestrianRoute(
              startX: fromLng,
              startY: fromLat,
              endX: stop.lng,
              endY: stop.lat,
              startName: fromStart ? _start!.displayName : '현재 위치',
              endName: stop.name,
            )
            // M27: 응답이 오지 않으면 실패로 보고 오류 카드([다시 시도])를 띄웁니다.
            .timeout(_waitLimit, onTimeout: () => null);
    // 기다리는 사이 다른 장소를 골랐다면 이 결과는 버립니다.
    if (request != _routeRequest || !mounted) return;
    _loadingRoute = false;

    if (route == null || route.path.length < 2) {
      // 첫 경로를 못 받으면 오류, 재탐색 실패면 기존 경로로 계속 안내합니다.
      if (_path.isEmpty) {
        _showError('경로를 불러오지 못했어요.\n인터넷 연결을 확인하고 다시 시도해 주세요.');
      }
      return;
    }

    _path = route.path;
    _remainingFrom = List<double>.filled(_path.length, 0);
    for (var i = _path.length - 2; i >= 0; i--) {
      _remainingFrom[i] = _remainingFrom[i + 1] +
          _meters(_path[i].$2, _path[i].$1, _path[i + 1].$2, _path[i + 1].$1);
    }
    _guides = route.guides;
    // 첫 안내(출발 지점)는 "어디를 따라 걸어가세요" 이므로 그다음 지점부터 따라갑니다.
    _guideIndex = _guides.length > 1 && _guides.first.turnType == 200 ? 1 : 0;
    _offRouteCount = 0;
    _map.setRoute(_path);

    // 출발점에서 시작한 경로: GPS 위치가 경로에 올라올 때까지 첫 안내를 그대로 보여줍니다.
    _joined = !fromStart;
    if (fromStart) {
      _remainingMeters = _remainingFrom.first;
      _distanceToGuide = _guides.isEmpty
          ? _remainingMeters
          : _meters(fromLat, fromLng, _guides[_guideIndex].lat,
              _guides[_guideIndex].lng);
      _map.focusPoint(fromLat, fromLng);
    }

    setState(() => _phase = _NavPhase.navigating);
    final current = _position;
    if (current != null) _updateProgress(current);
  }

  void _updateProgress(Position position) {
    final stop = _targetStop;
    if (stop == null) return;
    final lat = position.latitude;
    final lng = position.longitude;

    if (!_joined) {
      final (offset, _) = _projectOnPath(lat, lng);
      if (offset > _offRouteMeters) return; // 아직 출발점(경로)에 오지 않음

      // GPS 위치가 경로에 올라왔으니 이제부터는 실제 위치로 안내합니다.
      _joined = true;
      _map.setStart(null, null);
      _map.setFollow(true);
      setState(() {
        _start = null;
        _following = true;
      });
    }

    final (offset, remaining) = _projectOnPath(lat, lng);

    // 2026-11-24 버그 점검 L21: GPS 정확도가 35m 안일 때만, 장소 30m 안이거나 남은 경로 15m 안이면 도착
    if (isWalkArrival(
      accuracy: position.accuracy,
      straightMeters: _meters(lat, lng, stop.lat, stop.lng),
      remainingMeters: remaining,
      offRouteMeters: offset,
    )) {
      _arrive();
      return;
    }

    // 지나간 안내 지점은 건너뜁니다. (중간 지점을 놓쳐도 뒤 지점 근처면 따라잡음)
    for (var i = _guides.length - 1; i >= _guideIndex; i--) {
      final g = _guides[i];
      if (_meters(lat, lng, g.lat, g.lng) <= _guideReachedMeters) {
        _guideIndex = math.min(i + 1, _guides.length - 1);
        break;
      }
    }

    // 경로 이탈: GPS 가 정확할 때 두 번 연속 벗어나면 재탐색
    if (offset > _offRouteMeters && position.accuracy <= 35) {
      _offRouteCount++;
      if (_offRouteCount >= 2 &&
          !_loadingRoute &&
          DateTime.now().difference(_lastRouteAt) >= _rerouteInterval) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('경로를 벗어나 다시 찾고 있어요.'),
              duration: Duration(seconds: 2)),
        );
        _loadRoute(lat, lng);
      }
    } else {
      _offRouteCount = 0;
    }

    setState(() {
      _remainingMeters = remaining;
      _distanceToGuide = _guides.isEmpty
          ? remaining
          : _meters(
              lat, lng, _guides[_guideIndex].lat, _guides[_guideIndex].lng);
    });
  }

  /// 현재 위치를 경로 선에 투영해서 (경로에서 벗어난 거리, 도착까지 남은 경로 거리) 를 구합니다.
  (double, double) _projectOnPath(double lat, double lng) {
    var bestOffset = double.infinity;
    var bestRemaining = _remainingFrom.isEmpty ? 0.0 : _remainingFrom.first;

    // 짧은 거리라 위도/경도를 평면(m) 으로 근사합니다.
    const mPerLat = 111320.0;
    final mPerLng = 111320.0 * math.cos(lat * math.pi / 180);

    for (var i = 0; i < _path.length - 1; i++) {
      final ax = (_path[i].$1 - lng) * mPerLng;
      final ay = (_path[i].$2 - lat) * mPerLat;
      final bx = (_path[i + 1].$1 - lng) * mPerLng;
      final by = (_path[i + 1].$2 - lat) * mPerLat;
      final dx = bx - ax;
      final dy = by - ay;
      final lengthSq = dx * dx + dy * dy;
      final t = lengthSq == 0
          ? 0.0
          : ((-ax * dx - ay * dy) / lengthSq).clamp(0.0, 1.0);
      final px = ax + dx * t;
      final py = ay + dy * t;
      final offset = math.sqrt(px * px + py * py);
      if (offset < bestOffset) {
        bestOffset = offset;
        final segmentLength = math.sqrt(lengthSq);
        bestRemaining = _remainingFrom[i + 1] + segmentLength * (1 - t);
      }
    }
    return (bestOffset, bestRemaining);
  }

  /// 도착하면 안내를 멈추고, 아직 안 간 곳 중 첫 번째를 미리보기로 골라 둡니다.
  void _arrive() {
    if (!mounted) return;
    final target = _target;
    _map.setRoute(const []);
    setState(() {
      _phase = _NavPhase.arrived;
      if (target != null) _visited.add(target);
      _path = [];
      _guides = [];
      // 다음이 탈것 구간인 마지막 장소면 건너뛴 곳을 미리보기로 고르지 않고 다음 이동(카카오맵 등)을 앞에 둔다
      _selected = _showOnward ? null : _firstUnvisited;
    });
    _syncPins();
    if (target != null && target < widget.stops.length) widget.onArrived?.call(widget.stops[target]);
  }

  /// 마지막 장소에 도착했고 그다음이 탈것 구간이면 true ('다음은 대중교통 31분' + [카카오맵 길찾기])
  bool get _showOnward =>
      widget.onward != null && _phase == _NavPhase.arrived && _target == widget.stops.length - 1;

  void _recenter() {
    _map.setFollow(true);
    setState(() => _following = true);
  }

  // ── 출발 위치 ───────────────────────────────────────────

  /// '만날 장소 선택' 화면을 재사용해 출발 위치를 바꿉니다. (홈 기준 위치는 바꾸지 않음)
  Future<void> _pickStart() async {
    final picked = await Navigator.of(context).push<SelectedLocation>(
      MaterialPageRoute(builder: (_) => const LocationSearchScreen()),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _start = picked;
      _following = false;
    });
    _map.setStart(picked.y, picked.x);
    _map.focusPoint(picked.y, picked.x);
    _rerouteFromOrigin();
  }

  /// 출발점을 지우고 현재 GPS 위치에서 출발합니다.
  Future<void> _useGps() async {
    setState(() => _start = null);
    _map.setStart(null, null);
    _recenter();
    _rerouteFromOrigin();
    // 2026-11-24 버그 점검 M27: 위치 구독이 없으면(권한 거부·GPS 꺼짐) 다시 시작한다. 안 되면 오류 카드가 뜬다.
    if (_positionSub == null) await _startLocation();
  }

  /// 출발점이 바뀌었을 때, 안내 중이던 장소가 있으면 새 출발점에서 경로를 다시 찾습니다.
  void _rerouteFromOrigin() {
    final guiding = _phase == _NavPhase.navigating ||
        _phase == _NavPhase.loading ||
        (_phase == _NavPhase.error && _target != null);
    if (!guiding) {
      if (_phase == _NavPhase.error) {
        setState(() => _phase = _NavPhase.choosing);
      }
      return;
    }
    _map.setRoute(const []);
    setState(() {
      _phase = _NavPhase.loading;
      _path = [];
      _guides = [];
    });
    _loadingRoute = false; // 이전 출발점 기준 요청은 결과가 와도 버려집니다.
    final origin = _origin;
    // GPS 출발인데 아직 위치가 없으면, 위치가 들어올 때 _onPosition 에서 경로를 찾습니다.
    if (origin != null) _loadRoute(origin.$1, origin.$2);
  }

  static double _meters(double lat1, double lng1, double lat2, double lng2) {
    return Geolocator.distanceBetween(lat1, lng1, lat2, lng2);
  }

  // ── 화면 ─────────────────────────────────────────────
  // 밝은 카드 디자인: 위에는 흰 안내 카드(주황 회전 아이콘 + 큰 거리), 아래에는 흰 판
  // (남은 시간·도착 시각 → 장소 이름 → 1·2·3 코스 진행 줄 → 출발 위치 → 버튼).

  @override
  Widget build(BuildContext context) {
    _watchWaiting();
    return Scaffold(
      backgroundColor: Colors.white,
      body: Stack(
        children: [
          Positioned.fill(
            child: TmapNavigationMap(
              controller: _map,
              stops: [
                for (final s in widget.stops)
                  TmapMapStop(
                      number: s.number, name: s.name, lat: s.lat, lng: s.lng),
              ],
              courseLines: widget.courseLines,
              onwardStop: widget.onward == null
                  ? null
                  : TmapMapStop(
                      number: widget.onward!.stop.number,
                      name: widget.onward!.stop.name,
                      lat: widget.onward!.stop.lat,
                      lng: widget.onward!.stop.lng),
              onwardLine: widget.onward?.path ?? const [],
              onUserMoved: () {
                if (mounted) setState(() => _following = false);
              },
              onStopTapped: _selectByNumber,
            ),
          ),
          // 지도 위에 떠 있는 카드·버튼은 AboveFrame으로 감싼다: 웹에서는 지도(iframe)가 터치를 가져가서
          // 길안내·안내 종료가 안 눌렸다 (2026-12-09 아이폰 사파리). 앱에서는 아무 일도 하지 않는다.
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: AboveFrame(child: _buildTopCard()),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (!_following && _position != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 16, bottom: 12),
                    child: AboveFrame(child: _buildRecenterButton()),
                  ),
                AboveFrame(child: _buildBottomPanel()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget? _topCardContent() {
    switch (_phase) {
      case _NavPhase.choosing:
        // 고르는 중에는 지도를 가리지 않습니다. (출발점도 GPS 도 없을 때만 표시)
        if (_position != null || _start != null) return null;
        return _card(child: _statusRow('현재 위치를 찾고 있어요'));
      case _NavPhase.loading:
        return _card(
            child: _statusRow('${_targetStop?.name ?? ''}까지 경로를 찾고 있어요'));
      case _NavPhase.error:
        return _card(
          child: Row(
            children: [
              _iconBadge(Icons.error_outline_rounded,
                  color: AppColors.danger, background: AppColors.dangerSoft),
              const SizedBox(width: 14),
              Expanded(
                child: Text(_errorMessage,
                    style: AppText.label
                        .copyWith(fontWeight: FontWeight.w600, color: _text)),
              ),
              const SizedBox(width: 4),
              TextButton(
                onPressed: _retry,
                style: TextButton.styleFrom(foregroundColor: _primary),
                child: const Text('다시 시도',
                    style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        );
      case _NavPhase.arrived:
        final allVisited = _firstUnvisited == null;
        return _card(
          child: Row(
            children: [
              _iconBadge(Icons.check_rounded,
                  color: AppColors.success, background: AppColors.successSoft),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${_targetStop?.name ?? ''}에 도착했어요',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.headline,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _showOnward
                          ? '다음은 ${widget.onward!.headline}'
                          : allVisited
                              ? '코스를 모두 둘러봤어요'
                              : '다음엔 어디 갈까요?',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      case _NavPhase.navigating:
        final guide = _guides.isEmpty ? null : _guides[_guideIndex];
        final isDestination = guide == null ||
            guide.turnType == 201 ||
            _guideIndex == _guides.length - 1;
        final distance = isDestination ? _remainingMeters : _distanceToGuide;
        final action = isDestination ? '도착' : _turnLabel(guide.turnType);
        return _card(
          child: Row(
            children: [
              _iconBadge(
                isDestination ? Icons.flag_rounded : _turnIcon(guide.turnType),
                color: _primary,
                background: AppColors.primarySoft,
                size: 52,
                iconSize: 30,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text.rich(
                      TextSpan(children: [
                        TextSpan(
                            text: _formatMeters(distance), style: AppText.title1),
                        TextSpan(text: ' 앞 $action', style: AppText.title3),
                      ]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (!isDestination && guide.description.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        guide.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
    }
  }

  Widget _buildTopCard() {
    final content = _topCardContent();
    if (content == null) return const SizedBox.shrink();
    // 안내 중에 다른 장소를 미리보기하면, 지금 안내는 흐리게 보여 구분합니다.
    final previewingOther = _phase == _NavPhase.navigating &&
        _selected != null &&
        _selected != _target;
    return Opacity(opacity: previewingOther ? 0.55 : 1, child: content);
  }

  /// 지도 위에 떠 있는 흰 카드
  Widget _card({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        boxShadow: _floatingShadow,
      ),
      child: child,
    );
  }

  /// 연한 동그라미 안의 아이콘 (안내 카드 왼쪽)
  Widget _iconBadge(
    IconData icon, {
    required Color color,
    required Color background,
    double size = 44,
    double iconSize = 24,
  }) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: background, shape: BoxShape.circle),
      child: Icon(icon, size: iconSize, color: color),
    );
  }

  /// 기다리는 중 카드 내용: 돌아가는 동그라미 + 한 줄
  Widget _statusRow(String text) {
    return Row(
      children: [
        const SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.4, color: _primary),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Text(text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.bodyStrong),
        ),
      ],
    );
  }

  /// 지도를 다시 내 위치로 (지도를 끌어 따라가기가 꺼졌을 때만)
  Widget _buildRecenterButton() {
    return DecoratedBox(
      decoration: const BoxDecoration(
          shape: BoxShape.circle, boxShadow: _floatingShadow),
      child: Material(
        color: Colors.white,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: _recenter,
          child: const SizedBox(
            width: 48,
            height: 48,
            child: Icon(Icons.my_location_rounded, size: 22, color: _guideBlue),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomPanel() {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(
          20, 20, 20, 16 + MediaQuery.paddingOf(context).bottom),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
        boxShadow: [
          BoxShadow(color: Color(0x14000000), blurRadius: 20, offset: Offset(0, -4)),
        ],
      ),
      child: _buildPanelBody(),
    );
  }

  Widget _buildPanelBody() {
    final selected = _selected;
    final previewing = selected != null;
    final guiding =
        _phase == _NavPhase.navigating || _phase == _NavPhase.loading;
    final focus = selected ?? (guiding ? _target : null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (focus != null) ...[
          _buildSummary(widget.stops[focus], previewing: previewing),
          const SizedBox(height: 18),
        ],
        _buildCourseProgress(),
        const SizedBox(height: 16),
        if (_showOnward && !previewing) ...[
          _buildOnward(widget.onward!),
          const SizedBox(height: 14),
        ] else if (widget.onward != null) ...[
          _buildOnwardHint(widget.onward!),
          const SizedBox(height: 14),
        ],
        // 출발 위치: 고르는 중이거나, 정한 출발 위치에서 안내 중일 때 (GPS 로 안내 중이면 숨김)
        if (previewing || !guiding || _start != null) ...[
          _buildStartRow(),
          const SizedBox(height: 14),
        ],
        _buildActions(previewing: previewing, guiding: guiding),
      ],
    );
  }

  /// 남은 시간(크게) · 거리 · 도착 시각, 그 아래 장소 이름
  Widget _buildSummary(WalkNavStop stop, {required bool previewing}) {
    String? big;
    var small = '';
    if (!previewing && _phase == _NavPhase.navigating) {
      big = '${_minutes(_remainingMeters)}분';
      small =
          '${_formatMeters(_remainingMeters)} · ${_arrivalTime(_remainingMeters)} 도착';
    } else if (!previewing && _phase == _NavPhase.loading) {
      small = '경로를 찾고 있어요';
    } else {
      final origin = _origin;
      final estimate = origin == null
          ? null
          : _meters(origin.$1, origin.$2, stop.lat, stop.lng) * _routeFactor;
      if (estimate != null && estimate <= _maxWalkMeters) {
        big = '약 ${_minutes(estimate)}분';
        small = '걸어서 ${_formatMeters(estimate)}';
      }
      if (_visited.contains(widget.stops.indexOf(stop))) {
        small = small.isEmpty ? '다녀온 곳' : '$small · 다녀온 곳';
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (big != null || small.isNotEmpty) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              if (big != null) ...[
                Text(big, style: AppText.title2.copyWith(color: _primary)),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(small,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption),
              ),
            ],
          ),
          const SizedBox(height: 4),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: Text('${stop.number}. ${stop.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.title3),
            ),
            if (stop.category.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(_shortCategory(stop.category), style: AppText.caption),
            ],
          ],
        ),
      ],
    );
  }

  /// 1 ─ 2 ─ 3 코스 진행 줄. 다녀온 곳은 회색 체크, 지금 고른(안내 중인) 곳은 주황.
  /// 동그라미를 누르면 그 장소를 미리보기합니다. (핀이 작아 누르기 어려울 때도 여기서 고를 수 있음)
  Widget _buildCourseProgress() {
    final highlight = _selected ?? _target;
    final count = widget.stops.length;

    // i-1 → i 구간: i 를 다녀왔거나 지금 i 로 가는 중이면 주황
    bool segmentActive(int i) =>
        _visited.contains(i) ||
        (i == _target &&
            (_phase == _NavPhase.navigating || _phase == _NavPhase.loading));

    Widget line(bool active) => Container(
        height: 2, color: active ? _primary : AppColors.divider);
    final onward = widget.onward;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < count; i++)
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _select(i),
              child: Column(
                children: [
                  SizedBox(
                    height: 28,
                    child: Row(
                      children: [
                        Expanded(
                            child: i == 0
                                ? const SizedBox.shrink()
                                : line(segmentActive(i))),
                        _progressDot(i, highlighted: i == highlight),
                        Expanded(
                            child: i == count - 1
                                ? (onward == null ? const SizedBox.shrink() : _dashedLine())
                                : line(segmentActive(i + 1))),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      widget.stops[i].name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: AppText.small.copyWith(
                        fontWeight: FontWeight.w600,
                        color: i == highlight
                            ? _text
                            : _visited.contains(i)
                                ? AppColors.textTertiary
                                : _secondaryText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        // 걸어서 가지 않는 다음 장소: 회색 점선 + 탈것 아이콘 동그라미. 누르면 카카오맵 등 (2026-12-07)
        if (onward != null)
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _openOnward(onward),
              child: Column(
                children: [
                  SizedBox(
                    height: 28,
                    child: Row(
                      children: [
                        Expanded(child: _dashedLine()),
                        Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            border: Border.all(color: AppColors.textTertiary, width: 1.5),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '${onward.stop.number}',
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textTertiary),
                          ),
                        ),
                        const Expanded(child: SizedBox.shrink()),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      onward.stop.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: AppText.small.copyWith(fontWeight: FontWeight.w600, color: AppColors.textTertiary),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// 탈것 구간 회색 점선 (진행 줄)
  Widget _dashedLine() {
    return LayoutBuilder(builder: (context, constraints) {
      const dash = 4.0;
      const gap = 3.0;
      final count = math.max(1, (constraints.maxWidth / (dash + gap)).floor());
      return Row(
        children: [
          for (var i = 0; i < count; i++) ...[
            Container(width: dash, height: 2, color: AppColors.textTertiary),
            if (i < count - 1) const SizedBox(width: gap),
          ],
        ],
      );
    });
  }

  /// 안내 중 진행 줄 아래 한 줄: [버스] 2번 다음은 대중교통 31분 · 7016 → 2호선   [카카오맵 길찾기]
  Widget _buildOnwardHint(WalkNavOnward onward) {
    final last = widget.stops.isEmpty ? null : widget.stops.last;
    return Row(
      children: [
        Icon(onward.icon, size: 16, color: AppColors.textTertiary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '${last == null ? '' : '${last.number}번 '}다음은 ${onward.headline}'
            '${onward.detail.isEmpty ? '' : ' · ${onward.detail}'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.caption,
          ),
        ),
        const SizedBox(width: 8),
        _pillButton(_onwardLabel(onward), () => _openOnward(onward)),
      ],
    );
  }

  /// 다음 이동 버튼 글자: 타는 법을 알면 '타는 법 보기', 아니면 '카카오맵 길찾기'·'카카오 T'
  String _onwardLabel(WalkNavOnward onward) => onward.onShowSteps != null ? '타는 법 보기' : onward.buttonLabel;

  /// 다음 이동 버튼: 타는 법 아래 창(그 안에 카카오맵 버튼), 모르면 바로 카카오맵 등
  void _openOnward(WalkNavOnward onward) {
    final show = onward.onShowSteps;
    if (show != null) {
      show(context);
    } else {
      onward.onOpen();
    }
  }

  Widget _progressDot(int i, {required bool highlighted}) {
    final visited = _visited.contains(i);
    final Color fill = highlighted
        ? _primary
        : visited
            ? AppColors.textTertiary
            : Colors.white;
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: fill,
        shape: BoxShape.circle,
        border: highlighted || visited
            ? null
            : Border.all(color: AppColors.divider, width: 1.5),
      ),
      alignment: Alignment.center,
      child: visited
          ? const Icon(Icons.check_rounded, size: 16, color: Colors.white)
          : Text(
              '${widget.stops[i].number}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: highlighted ? Colors.white : _secondaryText,
              ),
            ),
    );
  }

  /// 출발 위치 줄: "출발  하안사거리   [내 위치로] [변경]"
  Widget _buildStartRow() {
    final start = _start;
    return Row(
      children: [
        const Icon(Icons.trip_origin_rounded,
            size: 16, color: AppColors.textTertiary),
        const SizedBox(width: 8),
        const Text('출발', style: AppText.caption),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            start?.displayName ?? '내 위치',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.caption
                .copyWith(fontWeight: FontWeight.w600, color: _text),
          ),
        ),
        if (start != null) ...[
          _pillButton('내 위치로', _useGps),
          const SizedBox(width: 6),
        ],
        _pillButton('변경', _pickStart, emphasized: true),
      ],
    );
  }

  /// 작은 알약 버튼 (출발 위치 줄)
  Widget _pillButton(String label, VoidCallback onTap, {bool emphasized = false}) {
    return Material(
      color: emphasized ? AppColors.primarySoft : AppColors.surface,
      shape: const StadiumBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Text(
            label,
            style: AppText.small.copyWith(
              fontWeight: FontWeight.w600,
              color: emphasized ? _primary : _secondaryText,
            ),
          ),
        ),
      ),
    );
  }

  /// 다음 이동 카드: [아이콘] 다음은 대중교통 31분 / 3번 ○○까지 · 7016 → 2호선
  Widget _buildOnward(WalkNavOnward onward) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        children: [
          _iconBadge(onward.icon, color: _primary, background: AppColors.primarySoft, size: 40, iconSize: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('다음은 ${onward.headline}', style: AppText.bodyStrong),
                if (onward.detail.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(onward.detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 아래 버튼: 미리보기면 [안내 종료·닫기] + [길안내], 아니면 [안내 종료] 하나.
  /// 마지막 장소에 도착했고 다음이 탈것 구간이면 [안내 종료] + [카카오맵 길찾기 등]
  Widget _buildActions({required bool previewing, required bool guiding}) {
    final closePreview = guiding && previewing;
    final secondary = _panelButton(
      closePreview ? '닫기' : '안내 종료',
      closePreview
          ? () {
              setState(() => _selected = null);
              _syncPins();
            }
          : () => Navigator.of(context).pop(),
    );
    final onward = widget.onward;
    if (!previewing && _showOnward && onward != null) {
      return Row(
        children: [
          Expanded(child: secondary),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: _panelButton(_onwardLabel(onward), () => _openOnward(onward), primary: true, icon: onward.icon),
          ),
        ],
      );
    }
    if (!previewing) return secondary;
    return Row(
      children: [
        Expanded(child: secondary),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: _panelButton(
            guiding ? '이곳으로 안내 바꾸기' : '길안내',
            _startGuide,
            primary: true,
          ),
        ),
      ],
    );
  }

  /// 아래 판 버튼. [primary] 면 주황(걷는 아이콘), 아니면 회색.
  Widget _panelButton(String label, VoidCallback onPressed, {bool primary = false, IconData icon = Icons.directions_walk_rounded}) {
    final foreground = primary ? Colors.white : _secondaryText;
    return PressScale(
      child: SizedBox(
        height: 52,
        child: Material(
          color: primary ? _primary : AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (primary) ...[
                  Icon(icon, size: 20, color: foreground),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodyStrong.copyWith(color: foreground),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// [meters] 를 걸으면 도착하는 시각 "14:32" (한국 시간)
  static String _arrivalTime(double meters) {
    final t = Kst.now().add(Duration(minutes: _minutes(meters)));
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  /// 카카오 카테고리 "A > B > C" 에서 마지막 이름만 보여 준다.
  static String _shortCategory(String category) =>
      category.split('>').last.trim();

  static int _minutes(double meters) =>
      math.max(1, (meters / _metersPerMinute).ceil());

  static String _formatMeters(double meters) {
    if (meters < 1000) return '${(meters / 10).round() * 10}m';
    return '${(meters / 1000).toStringAsFixed(1)}km';
  }

  /// TMAP turnType 코드 → 짧은 안내 문구
  static String _turnLabel(int turnType) {
    switch (turnType) {
      case 12:
      case 16:
      case 17:
        return '좌회전';
      case 13:
      case 18:
      case 19:
        return '우회전';
      case 14:
        return '유턴';
      case 125:
        return '육교';
      case 126:
        return '지하보도';
      case 127:
      case 129:
        return '계단';
      case 128:
        return '경사로';
      case 218:
        return '엘리베이터';
      default:
        if (turnType >= 211 && turnType <= 217) return '횡단보도';
        return '직진';
    }
  }

  static IconData _turnIcon(int turnType) {
    switch (turnType) {
      case 12:
      case 16:
      case 17:
        return Icons.turn_left_rounded;
      case 13:
      case 18:
      case 19:
        return Icons.turn_right_rounded;
      case 14:
        return Icons.u_turn_left_rounded;
      case 127:
      case 129:
        return Icons.stairs_rounded;
      case 218:
        return Icons.elevator_rounded;
      default:
        if (turnType >= 211 && turnType <= 217) {
          return Icons.directions_walk_rounded;
        }
        return Icons.straight_rounded;
    }
  }
}
