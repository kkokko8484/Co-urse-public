import 'dart:async';
import '../app_colors.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../services/location_service.dart';
import '../services/tmap_service.dart';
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

enum _NavPhase { choosing, loading, navigating, arrived, error }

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

  const WalkNavigationScreen({
    super.key,
    required this.stops,
    this.meetingLocation,
    this.courseLines = const [],
  });

  @override
  State<WalkNavigationScreen> createState() => _WalkNavigationScreenState();
}

class _WalkNavigationScreenState extends State<WalkNavigationScreen> {
  static const _primary = AppColors.primary;
  static const _text = AppColors.textPrimary;
  static const _secondaryText = AppColors.textSecondary;
  static const _guideBlue = Color(0xFF2F6BFF);
  static const _chipBorder = AppColors.divider;
  static const _startColor = AppColors.textSecondary;

  // 판정 기준 (도보 GPS 오차 10~20m 를 감안한 값)
  static const _arriveMeters = 30.0; // 장소까지 이 거리 안이면 도착
  static const _guideReachedMeters = 15.0; // 안내 지점까지 이 거리 안이면 다음 안내로
  static const _offRouteMeters = 40.0; // 경로 선에서 이만큼 벗어나면 이탈
  static const _maxWalkMeters = 20000.0; // 이보다 멀면 도보 안내를 하지 않음
  static const _rerouteInterval =
      Duration(seconds: 20); // 재탐색 최소 간격 (API 호출 수 제한)
  static const _metersPerMinute = 4000 / 60; // 평균 보행 속도 4km/h
  static const _routeFactor = 1.3; // 직선거리 → 실제 걷는 거리 보정 (미리보기 추정용)

  final TmapService _tmap = TmapService();
  final LocationService _locationService = LocationService();
  final TmapNavigationMapController _map = TmapNavigationMapController();

  StreamSubscription<Position>? _positionSub;
  Position? _position;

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
    // 지도 위젯이 만들어진 뒤에 핀 상태를 보냅니다.
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncPins());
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
    _positionSub?.cancel();
    super.dispose();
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
    }

    await _positionSub?.cancel();
    _positionSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 3,
      ),
    ).listen(
      _onPosition,
      onError: (Object e) => _showError('현재 위치를 가져오지 못했어요.\n$e'),
    );
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() {
      _phase = _NavPhase.error;
      _errorMessage = message;
    });
  }

  /// 오류 카드의 [다시 시도]. 안내 중이던 장소가 있으면 그 경로를 다시 찾습니다.
  Future<void> _retry() async {
    setState(() =>
        _phase = _target == null ? _NavPhase.choosing : _NavPhase.loading);
    if (_positionSub == null) await _startLocation();
    final origin = _origin;
    if (_target != null && origin != null) _loadRoute(origin.$1, origin.$2);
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
    // 걷는 중일 때만 방향을 믿을 수 있습니다.
    final heading =
        position.speed > 0.5 && position.heading >= 0 ? position.heading : null;
    _map.updateMe(position.latitude, position.longitude, heading);

    if (_phase == _NavPhase.loading &&
        _path.isEmpty &&
        !_loadingRoute &&
        _start == null) {
      _loadRoute(position.latitude, position.longitude);
    } else if (_phase == _NavPhase.navigating) {
      _updateProgress(position);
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
    if (origin != null) _loadRoute(origin.$1, origin.$2);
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
    if (straight <= _arriveMeters) {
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

    final route = await _tmap.pedestrianRoute(
      startX: fromLng,
      startY: fromLat,
      endX: stop.lng,
      endY: stop.lat,
      startName: fromStart ? _start!.displayName : '현재 위치',
      endName: stop.name,
    );
    // 기다리는 사이 다른 장소를 골랐다면 이 결과는 버립니다.
    if (request != _routeRequest || !mounted) return;
    _loadingRoute = false;

    if (route == null || route.path.length < 2) {
      // 첫 경로를 못 받으면 오류, 재탐색 실패면 기존 경로로 계속 안내합니다.
      if (_path.isEmpty) {
        _showError('경로를 불러오지 못했어요.\n네트워크 또는 TMAP 키를 확인해주세요.');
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

    if (_meters(lat, lng, stop.lat, stop.lng) <= _arriveMeters) {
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

    final (offset, remaining) = _projectOnPath(lat, lng);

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
      _selected = _firstUnvisited;
    });
    _syncPins();
  }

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
  void _useGps() {
    setState(() => _start = null);
    _map.setStart(null, null);
    _recenter();
    _rerouteFromOrigin();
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

  @override
  Widget build(BuildContext context) {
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
              onUserMoved: () {
                if (mounted) setState(() => _following = false);
              },
              onStopTapped: _selectByNumber,
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: _buildTopCard(),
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
                    child: FloatingActionButton.small(
                      heroTag: 'walk-nav-recenter',
                      backgroundColor: Colors.white,
                      foregroundColor: _guideBlue,
                      onPressed: _recenter,
                      child: const Icon(Icons.my_location_rounded),
                    ),
                  ),
                _buildBottomPanel(),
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
        return _card(
          color: Colors.white,
          child: const Row(
            children: [
              SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.4, color: _primary)),
              SizedBox(width: 14),
              Text('현재 위치를 찾고 있어요', style: AppText.bodyStrong),
            ],
          ),
        );
      case _NavPhase.loading:
        return _card(
          color: Colors.white,
          child: Row(
            children: [
              const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.4, color: _primary)),
              const SizedBox(width: 14),
              Expanded(
                child: Text('${_targetStop?.name ?? ''}까지 경로를 찾고 있어요',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodyStrong),
              ),
            ],
          ),
        );
      case _NavPhase.error:
        return _card(
          color: Colors.white,
          child: Row(
            children: [
              const Icon(Icons.error_outline_rounded, color: AppColors.danger),
              const SizedBox(width: 12),
              Expanded(
                child: Text(_errorMessage,
                    style: AppText.label
                        .copyWith(fontWeight: FontWeight.w600, color: _text)),
              ),
              TextButton(onPressed: _retry, child: const Text('다시 시도')),
            ],
          ),
        );
      case _NavPhase.arrived:
        final allVisited = _firstUnvisited == null;
        return _card(
          color: _primary,
          child: Row(
            children: [
              const Icon(Icons.flag_rounded, color: Colors.white, size: 30),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${_targetStop?.name ?? ''}에 도착했어요 🙂',
                      style: AppText.title3.copyWith(color: Colors.white),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      allVisited ? '코스를 모두 둘러봤어요!' : '다음엔 어디 갈까요?',
                      style: AppText.caption.copyWith(
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.9)),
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
        return _card(
          color: _guideBlue,
          child: Row(
            children: [
              Icon(
                  isDestination
                      ? Icons.flag_rounded
                      : _turnIcon(guide.turnType),
                  color: Colors.white,
                  size: 40),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_targetStop != null) ...[
                      Text(
                        '${_targetStop!.number}. ${_targetStop!.name} 가는 길'
                        '${!_joined && _start != null ? ' · ${_start!.displayName}에서 출발' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.small.copyWith(
                            fontWeight: FontWeight.w600,
                            color: Colors.white.withValues(alpha: 0.8)),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      isDestination
                          ? '${_formatMeters(_remainingMeters)} 앞 도착'
                          : '${_formatMeters(_distanceToGuide)} 앞 ${_turnLabel(guide.turnType)}',
                      style: AppText.title1.copyWith(color: Colors.white),
                    ),
                    if (guide != null && !isDestination) ...[
                      const SizedBox(height: 3),
                      Text(
                        guide.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption.copyWith(
                            fontWeight: FontWeight.w600,
                            color: Colors.white.withValues(alpha: 0.9)),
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

  Widget _card({required Color color, required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        // 지도 위에 떠 있는 카드라 읽기 쉽도록 옅은 그림자만 둔다.
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 12,
              offset: const Offset(0, 3))
        ],
      ),
      child: child,
    );
  }

  Widget _buildBottomPanel() {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(
          0, 16, 0, 14 + MediaQuery.of(context).padding.bottom),
      // 지도 위 하단 패널: 지도와 구분되도록 옅은 그림자만 둔다.
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.10),
              blurRadius: 14,
              offset: const Offset(0, -3))
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildStartBar(),
          _buildStopChips(),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _buildPanelBody(),
          ),
        ],
      ),
    );
  }

  /// 출발 위치 줄: "출발: 하안사거리  [내 위치로] [변경]"
  Widget _buildStartBar() {
    final start = _start;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 8, 6),
      child: Row(
        children: [
          const Icon(Icons.trip_origin_rounded, size: 16, color: _startColor),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '출발: ${start?.displayName ?? '내 위치(GPS)'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption
                  .copyWith(fontWeight: FontWeight.w600, color: _text),
            ),
          ),
          if (start != null)
            TextButton(
              onPressed: _useGps,
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              child: const Text('내 위치로',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          TextButton(
            onPressed: _pickStart,
            style: TextButton.styleFrom(
                foregroundColor: _primary,
                visualDensity: VisualDensity.compact),
            child: const Text('변경',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  /// 하단 장소 칩 줄. 핀이 작아 누르기 어려울 때도 여기서 고를 수 있습니다.
  Widget _buildStopChips() {
    final highlight = _selected ?? _target;
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: widget.stops.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final stop = widget.stops[i];
          final isHighlighted = i == highlight;
          final visited = _visited.contains(i);
          return GestureDetector(
            onTap: () => _select(i),
            child: Container(
              padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
              decoration: BoxDecoration(
                color: isHighlighted ? AppColors.primarySoft : Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: isHighlighted ? _primary : _chipBorder, width: 1.2),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 13,
                    backgroundColor: visited && !isHighlighted
                        ? AppColors.textTertiary
                        : _primary,
                    child: visited
                        ? const Icon(Icons.check_rounded,
                            size: 15, color: Colors.white)
                        : Text('${stop.number}',
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Colors.white)),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    stop.name,
                    style: AppText.caption.copyWith(
                        fontWeight: FontWeight.w600,
                        color:
                            visited && !isHighlighted ? _secondaryText : _text),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPanelBody() {
    final selected = _selected;
    if (selected != null) return _buildPreview(widget.stops[selected]);

    final target = _targetStop;
    final guiding =
        _phase == _NavPhase.navigating || _phase == _NavPhase.loading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (guiding && target != null) ...[
          Text(target.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.title3),
          const SizedBox(height: 6),
          Text(
            [
              if (target.category.isNotEmpty) _shortCategory(target.category),
              if (_phase == _NavPhase.navigating)
                '${_formatMeters(_remainingMeters)} · 약 ${_minutes(_remainingMeters)}분',
            ].join('  ·  '),
            style: AppText.caption,
          ),
          const SizedBox(height: 14),
        ],
        _secondaryButton('안내 종료', () => Navigator.of(context).pop()),
      ],
    );
  }

  /// 장소 미리보기: 이름, 카테고리, 예상 도보 시간, [길안내]
  Widget _buildPreview(WalkNavStop stop) {
    final origin = _origin;
    final estimate = origin == null
        ? null
        : _meters(origin.$1, origin.$2, stop.lat, stop.lng) * _routeFactor;
    final guiding =
        _phase == _NavPhase.navigating || _phase == _NavPhase.loading;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(stop.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.title3),
        const SizedBox(height: 6),
        Text(
          [
            if (stop.category.isNotEmpty) _shortCategory(stop.category),
            if (_visited.contains(widget.stops.indexOf(stop))) '다녀온 곳',
            if (estimate != null && estimate <= _maxWalkMeters)
              '도보 약 ${_minutes(estimate)}분 (${_formatMeters(estimate)})',
          ].join('  ·  '),
          style: AppText.caption,
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _secondaryButton(
                guiding ? '닫기' : '안내 종료',
                guiding
                    ? () {
                        setState(() => _selected = null);
                        _syncPins();
                      }
                    : () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                onPressed: _startGuide,
                icon: const Icon(Icons.directions_walk_rounded, size: 20),
                label: Text(guiding ? '이곳으로 안내 바꾸기' : '길안내'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _secondaryButton(String label, VoidCallback onPressed) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        onPressed: onPressed,
        child: Text(label),
      ),
    );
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
