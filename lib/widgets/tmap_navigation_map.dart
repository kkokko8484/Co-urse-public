import 'dart:convert';
import '../app_colors.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../config/api_keys.dart';
import '../web/web_bridge.dart';
import 'tmap_route_map.dart';

/// [TmapNavigationMap] 을 바깥(안내 화면)에서 조작하는 컨트롤러.
/// 지도가 아직 준비되지 않았을 때 보낸 명령은 준비된 뒤에 실행됩니다.
/// (지도 위젯이 만들어지기 전에 보낸 명령도 쌓아 뒀다가 지도가 생기면 보냅니다)
class TmapNavigationMapController {
  _TmapNavigationMapState? _state;

  /// 지도 위젯이 생기기 전에 보낸 명령 (보낸 순서대로)
  // 2026-11-24 버그 점검 M28: 지도 위젯이 생기기 전에 보낸 명령(출발 핀, 출발점으로 이동)이 조용히 버려졌다.
  final List<String> _queued = [];

  void _send(String script) {
    final state = _state;
    if (state == null) {
      _queued.add(script);
    } else {
      state._run(script);
    }
  }

  /// [prefix] 로 시작하는 명령은 마지막 것만 남깁니다.
  void _sendLatest(String prefix, String script) {
    final state = _state;
    if (state == null) {
      _queued.removeWhere((s) => s.startsWith(prefix));
      _queued.add(script);
    } else {
      state._runLatest(prefix, script);
    }
  }

  /// 지도 위젯이 생기기 전에 쌓아 둔 명령 (테스트용)
  @visibleForTesting
  List<String> get debugQueuedScripts => List.unmodifiable(_queued);

  /// 지도 위젯이 생기면 쌓아 둔 명령을 넘깁니다. (지도가 준비되기 전이면 지도 쪽에서 다시 기다림)
  void _attach(_TmapNavigationMapState state) {
    _state = state;
    final scripts = List<String>.of(_queued);
    _queued.clear();
    scripts.forEach(state._run);
  }

  /// 지도에 그릴 현재 구간 경로. 각 좌표는 (경도, 위도) 입니다.
  void setRoute(List<(double, double)> path) {
    final data = jsonEncode(path.map((p) => [p.$1, p.$2]).toList());
    _send('setRoute($data)');
  }

  /// 내 위치를 옮깁니다. [heading] 은 보고 있는 방향(도, 북쪽 0), 모르면 null (파란 점).
  void updateMe(double lat, double lng, double? heading) {
    _send('updateMe($lat, $lng, ${_headingJs(heading)})');
  }

  /// 내 위치 화살표의 방향만 바꿉니다. (나침반처럼 자주 바뀌는 값, 마커를 다시 만들지 않음)
  /// 지도가 준비되기 전에 여러 번 불러도 마지막 값만 보냅니다.
  void setHeading(double? heading) {
    _sendLatest('setHeading(', 'setHeading(${_headingJs(heading)})');
  }

  static String _headingJs(double? heading) =>
      heading == null ? 'null' : heading.toStringAsFixed(1);

  /// true 면 지도가 내 위치를 따라 움직입니다.
  void setFollow(bool follow) {
    _send('setFollow($follow)');
  }

  /// 핀 모양을 바꿉니다. [selected] 는 고른 핀 번호(없으면 null),
  /// [visited] 는 이미 도착한 핀 번호들(회색 + 체크).
  void setStopStates({int? selected, Set<int> visited = const {}}) {
    _send(
        'setStopStates(${selected ?? 'null'}, ${jsonEncode(visited.toList())})');
  }

  /// 따라가기를 끄고 해당 핀으로 지도를 옮깁니다.
  void focusStop(int number) {
    _send('focusStop($number)');
  }

  /// 따라가기를 끄고 해당 좌표로 지도를 옮깁니다.
  void focusPoint(double lat, double lng) {
    _send('focusPoint($lat, $lng)');
  }

  /// 출발점 핀을 찍습니다. null 이면 지웁니다.
  void setStart(double? lat, double? lng) {
    _send(lat == null || lng == null
        ? 'setStart(null, null)'
        : 'setStart($lat, $lng)');
  }
}

/// 도보 안내 모드용 TMAP 웹 지도.
/// 번호 핀, 현재 구간 경로 선, 내 위치 점을 그리고 내 위치를 따라 이동합니다.
class TmapNavigationMap extends StatefulWidget {
  final TmapNavigationMapController controller;
  final List<TmapMapStop> stops;

  /// 장소끼리 잇는 전체 코스 경로 (구간별, 각 좌표는 (경도, 위도)).
  /// 현재 구간 경로 아래에 연하게 깔립니다.
  final List<List<(double, double)>> courseLines;

  /// 사용자가 지도를 직접 움직여서 따라가기가 꺼졌을 때 호출됩니다.
  final VoidCallback? onUserMoved;

  /// 번호 핀을 눌렀을 때 그 핀 번호로 호출됩니다.
  final ValueChanged<int>? onStopTapped;

  /// 걸어서 안내하는 마지막 장소 다음에 탈것으로 갈 장소 (회색 핀, 걸어서 안내하지 않음). 없으면 null
  final TmapMapStop? onwardStop;

  /// 그 장소까지 탈것으로 가는 길 (경도, 위도). 점선으로 그린다. 비어 있으면 직선
  final List<(double, double)> onwardLine;

  const TmapNavigationMap({
    super.key,
    required this.controller,
    required this.stops,
    this.courseLines = const [],
    this.onUserMoved,
    this.onStopTapped,
    this.onwardStop,
    this.onwardLine = const [],
  });

  @override
  State<TmapNavigationMap> createState() => _TmapNavigationMapState();
}

class _TmapNavigationMapState extends State<TmapNavigationMap> {
  static const _background = Color(0xFFF3EFE8);
  static const _primary = AppColors.primary;

  WebViewController? _controller;
  // 웹(아이폰 사파리 등)에서는 WebView 대신 iframe으로 띄운다 (lib/web/web_bridge.dart)
  HtmlFrame? _frame;
  final List<String> _pending = [];
  bool _isReady = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.controller._attach(this);

    if (ApiKeys.tmapAppKey.isEmpty) {
      _error = 'TMAP 키가 없어 지도를 표시할 수 없어요.';
      return;
    }

    if (kIsWeb) {
      _frame = HtmlFrame(html: _buildHtml(), onMessage: _onText);
      return;
    }
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(_background)
      ..addJavaScriptChannel('FlutterMap', onMessageReceived: (m) => _onText(m.message))
      ..setOnConsoleMessage((message) {
        if (message.level == JavaScriptLogLevel.error) {
          debugPrint('TMAP 안내 지도 콘솔: ${message.message}');
        }
      })
      ..loadHtmlString(_buildHtml(), baseUrl: 'https://localhost/');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 웹: 이 화면 위에 대화상자·시트가 떠 있으면 지도(iframe)가 터치를 가져가지 않게 한다
    // (2026-12-09. 지도 위에 떠 있는 카드·버튼은 화면 쪽에서 AboveFrame으로 감싼다)
    _frame?.acceptsTouch = ModalRoute.isCurrentOf(context) ?? true;
  }

  @override
  void dispose() {
    if (widget.controller._state == this) widget.controller._state = null;
    _frame?.dispose();
    super.dispose();
  }

  void _run(String script) {
    if (_error != null) return;
    if (!_isReady) {
      _pending.add(script);
      return;
    }
    final frame = _frame;
    if (frame != null) {
      frame.run(script);
      return;
    }
    _controller?.runJavaScript(script).catchError((Object e) {
      debugPrint('TMAP 안내 지도 명령 실패: $e');
    });
  }

  /// [prefix] 로 시작하는 명령은 준비 전에 쌓이지 않게 마지막 것만 남깁니다.
  void _runLatest(String prefix, String script) {
    if (_error != null) return;
    if (!_isReady) {
      _pending.removeWhere((s) => s.startsWith(prefix));
      _pending.add(script);
      return;
    }
    _run(script);
  }

  void _onText(String text) {
    // 2026-11-24 버그 점검 L18: 지도를 불러오는 중에 화면을 나가면 'ready'가 늦게 와서 dispose 뒤 setState 예외가 났다.
    if (!mounted) return;
    if (text == 'ready') {
      setState(() => _isReady = true);
      final scripts = List<String>.of(_pending);
      _pending.clear();
      scripts.forEach(_run);
    } else if (text == 'userMoved') {
      widget.onUserMoved?.call();
    } else if (text.startsWith('stop:')) {
      final number = int.tryParse(text.substring(5));
      if (number != null) widget.onStopTapped?.call(number);
    } else if (text.startsWith('error:')) {
      debugPrint('TMAP 안내 지도 오류: ${text.substring(6)}');
      if (mounted) setState(() => _error = '지도를 불러오지 못했어요.');
    }
  }

  String _buildHtml() {
    final stops = jsonEncode(widget.stops.map((s) => s.toJson()).toList())
        .replaceAll('</', '<\\/');
    final courseLines = jsonEncode([
      for (final line in widget.courseLines) [for (final p in line) [p.$1, p.$2]],
    ]);
    final onward = widget.onwardStop;
    final onwardStop = onward == null ? 'null' : jsonEncode(onward.toJson()).replaceAll('</', '<\\/');
    final onwardLine = jsonEncode([for (final p in widget.onwardLine) [p.$1, p.$2]]);
    final appKey = Uri.encodeQueryComponent(ApiKeys.tmapAppKey);

    return '''
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
<link rel="icon" href="data:,"><!-- favicon 요청을 막아 불필요한 리소스 오류 로그를 없앰 -->
<style>
  html, body, #map { margin: 0; padding: 0; width: 100%; height: 100%; overflow: hidden; background: #F3EFE8; }
</style>
<script>
  window.onerror = function (msg, src, line) {
    try { FlutterMap.postMessage('error:' + msg + ' (line ' + line + ')'); } catch (e) {}
  };
</script>
<script src="https://apis.openapi.sk.com/tmap/jsv2?version=1&appKey=$appKey"></script>
</head>
<body>
<div id="map"></div>
<script>
  var STOPS = $stops;
  var COURSE_LINES = $courseLines;
  var ONWARD_STOP = $onwardStop;
  var ONWARD_LINE = $onwardLine;
  var map = null;
  var routeLines = [];
  var meMarker = null;
  var follow = true;

  var stopMarkers = [];
  var selectedStop = null;
  var visitedStops = [];
  var lastTapAt = 0;

  // 번호 핀 (앱 주황). 고른 핀은 크게, 도착한 핀은 회색 + 체크 선으로 그립니다.
  function pinSize(n) { return n === selectedStop ? 48 : 36; }

  function pinIcon(n) {
    var size = pinSize(n);
    var done = visitedStops.indexOf(n) >= 0 && n !== selectedStop;
    var fill = done ? '#B0B8C1' : '#FF7A29';
    var r = size / 2 - 2.5;
    var mark = done
      ? '<path d="M' + size * 0.31 + ' ' + size * 0.52 + ' L' + size * 0.44 + ' ' + size * 0.65 + ' L' + size * 0.69 + ' ' + size * 0.38 + '" fill="none" stroke="#FFFFFF" stroke-width="' + size * 0.09 + '" stroke-linecap="round" stroke-linejoin="round"/>'
      : '<text x="' + size / 2 + '" y="' + (size / 2 + size * 0.15) + '" text-anchor="middle" font-family="sans-serif" font-size="' + Math.round(size * 0.42) + '" font-weight="800" fill="#FFFFFF">' + n + '</text>';
    var svg =
      '<svg xmlns="http://www.w3.org/2000/svg" width="' + size + '" height="' + size + '" viewBox="0 0 ' + size + ' ' + size + '">' +
      '<circle cx="' + size / 2 + '" cy="' + size / 2 + '" r="' + r + '" fill="' + fill + '" stroke="#FFFFFF" stroke-width="3"/>' +
      mark +
      '</svg>';
    return 'data:image/svg+xml;charset=UTF-8,' + encodeURIComponent(svg);
  }

  // 핀 탭을 앱으로 전달합니다. (기기에 따라 click/touchend 중 하나만 오거나 둘 다 와서 중복을 막음)
  function onPinTap(n) {
    var now = Date.now();
    if (now - lastTapAt < 400) return;
    lastTapAt = now;
    FlutterMap.postMessage('stop:' + n);
  }

  function drawStops() {
    stopMarkers.forEach(function (m) { m.setMap(null); });
    stopMarkers = STOPS.map(function (s) {
      var size = pinSize(s.n);
      var marker = new Tmapv2.Marker({
        position: new Tmapv2.LatLng(s.lat, s.lng),
        icon: pinIcon(s.n),
        iconSize: new Tmapv2.Size(size, size),
        anchor: 'center',
        title: s.name,
        map: map
      });
      ['click', 'touchend'].forEach(function (type) {
        try { marker.addListener(type, function () { onPinTap(s.n); }); } catch (e) {}
      });
      return marker;
    });
  }

  function setStopStates(selected, visited) {
    selectedStop = selected;
    visitedStops = visited || [];
    drawStops();
  }

  function focusStop(n) {
    var s = STOPS.filter(function (x) { return x.n === n; })[0];
    if (!s) return;
    follow = false;
    map.setCenter(new Tmapv2.LatLng(s.lat, s.lng));
  }

  function focusPoint(lat, lng) {
    follow = false;
    map.setCenter(new Tmapv2.LatLng(lat, lng));
  }

  // 남색 "출발" 핀 (민트는 AI 표시에만 쓰므로 글자색과 같은 남색)
  var startMarker = null;
  function setStart(lat, lng) {
    if (startMarker) startMarker.setMap(null);
    startMarker = null;
    if (lat === null || lng === null) return;
    var svg =
      '<svg xmlns="http://www.w3.org/2000/svg" width="44" height="26" viewBox="0 0 44 26">' +
      '<rect x="1.5" y="1.5" width="41" height="23" rx="11.5" fill="#191F28" stroke="#FFFFFF" stroke-width="3"/>' +
      '<text x="22" y="17.5" text-anchor="middle" font-family="sans-serif" font-size="11" font-weight="900" fill="#FFFFFF">출발</text>' +
      '</svg>';
    startMarker = new Tmapv2.Marker({
      position: new Tmapv2.LatLng(lat, lng),
      icon: 'data:image/svg+xml;charset=UTF-8,' + encodeURIComponent(svg),
      iconSize: new Tmapv2.Size(44, 26),
      anchor: 'center',
      map: map
    });
  }

  // 내 위치: 보는 방향을 알면 파란 화살표, 모르면 파란 점.
  // HTML 마커라 화살표는 CSS 로 돌리기만 합니다. (마커를 다시 만들지 않아 깜빡이지 않고, 지도를 움직여도 방향이 유지됨)
  var meHeading = null;
  var meAngle = 0; // 실제로 돌린 각도. 359도 → 1도처럼 넘어갈 때 한 바퀴 돌지 않도록 누적합니다.

  function meHtml() {
    return '<div style="width:48px;height:48px;position:relative;pointer-events:none">' +
      '<div style="position:absolute;left:4px;top:4px;width:40px;height:40px;border-radius:50%;background:rgba(47,107,255,0.16);border:1px solid rgba(47,107,255,0.28);box-sizing:border-box"></div>' +
      '<svg id="me-dot" width="48" height="48" viewBox="0 0 48 48" style="position:absolute;left:0;top:0">' +
      '<circle cx="24" cy="24" r="8" fill="#2F6BFF" stroke="#FFFFFF" stroke-width="3"/></svg>' +
      '<svg id="me-arrow" width="48" height="48" viewBox="0 0 48 48" style="position:absolute;left:0;top:0;display:none;transform-origin:24px 24px;transition:transform 150ms linear;filter:drop-shadow(0 1px 2px rgba(0,0,0,0.28))">' +
      '<path d="M24 9 L35 36 L24 30.5 L13 36 Z" fill="#2F6BFF" stroke="#FFFFFF" stroke-width="3" stroke-linejoin="round"/></svg>' +
      '</div>';
  }

  function applyHeading() {
    var dot = document.getElementById('me-dot');
    var arrow = document.getElementById('me-arrow');
    if (!dot || !arrow) return;
    if (meHeading === null) {
      arrow.style.display = 'none';
      dot.style.display = 'block';
      return;
    }
    var diff = ((meHeading - meAngle) % 360 + 540) % 360 - 180;
    meAngle += diff;
    arrow.style.transform = 'rotate(' + meAngle + 'deg)';
    arrow.style.display = 'block';
    dot.style.display = 'none';
  }

  function setHeading(heading) {
    meHeading = heading;
    applyHeading();
  }

  function setRoute(points) {
    routeLines.forEach(function (line) { line.setMap(null); });
    routeLines = [];
    if (!points || points.length < 2) return;
    var path = points.map(function (p) { return new Tmapv2.LatLng(p[1], p[0]); });
    routeLines.push(new Tmapv2.Polyline({ path: path, strokeColor: '#FFFFFF', strokeWeight: 10, map: map }));
    routeLines.push(new Tmapv2.Polyline({ path: path, strokeColor: '#FF7A29', strokeWeight: 6, map: map }));
  }

  // 1 → 2 → 3 전체 코스. 지도를 만들 때 한 번만, 현재 구간 경로보다 먼저 그려서 아래에 깔립니다.
  function drawCourseLines() {
    COURSE_LINES.forEach(function (points) {
      if (!points || points.length < 2) return;
      var path = points.map(function (p) { return new Tmapv2.LatLng(p[1], p[0]); });
      new Tmapv2.Polyline({ path: path, strokeColor: '#FFFFFF', strokeWeight: 8, map: map });
      new Tmapv2.Polyline({ path: path, strokeColor: '#FFC4A3', strokeWeight: 5, map: map });
    });
    drawOnward();
  }

  // 걸어서 안내하는 마지막 장소 다음 탈것 구간 (2026-12-07): 회색 점선 + 회색 번호 핀. 누르지 않는다.
  function drawOnward() {
    if (!ONWARD_STOP) return;
    var last = STOPS.length ? STOPS[STOPS.length - 1] : null;
    var points = ONWARD_LINE.length >= 2
      ? ONWARD_LINE
      : (last ? [[last.lng, last.lat], [ONWARD_STOP.lng, ONWARD_STOP.lat]] : []);
    if (points.length >= 2) {
      var path = points.map(function (p) { return new Tmapv2.LatLng(p[1], p[0]); });
      new Tmapv2.Polyline({ path: path, strokeColor: '#FFFFFF', strokeWeight: 8, map: map });
      new Tmapv2.Polyline({ path: path, strokeColor: '#8B95A1', strokeWeight: 5, strokeStyle: 'dash', map: map });
    }
    var size = 34;
    var svg =
      '<svg xmlns="http://www.w3.org/2000/svg" width="' + size + '" height="' + size + '" viewBox="0 0 ' + size + ' ' + size + '">' +
      '<circle cx="17" cy="17" r="14.5" fill="#8B95A1" stroke="#FFFFFF" stroke-width="3"/>' +
      '<text x="17" y="22" text-anchor="middle" font-family="sans-serif" font-size="14" font-weight="800" fill="#FFFFFF">' + ONWARD_STOP.n + '</text>' +
      '</svg>';
    new Tmapv2.Marker({
      position: new Tmapv2.LatLng(ONWARD_STOP.lat, ONWARD_STOP.lng),
      icon: 'data:image/svg+xml;charset=UTF-8,' + encodeURIComponent(svg),
      iconSize: new Tmapv2.Size(size, size),
      anchor: 'center',
      title: ONWARD_STOP.name,
      map: map
    });
  }

  function updateMe(lat, lng, heading) {
    var pos = new Tmapv2.LatLng(lat, lng);
    meHeading = heading;
    // 마커는 한 번만 만들고 이후엔 위치만 옮깁니다.
    if (meMarker) {
      meMarker.setPosition(pos);
    } else {
      meMarker = new Tmapv2.Marker({
        position: pos,
        iconHTML: meHtml(),
        iconSize: new Tmapv2.Size(48, 48),
        anchor: 'center',
        map: map
      });
    }
    applyHeading();
    if (follow) map.setCenter(pos);
  }

  function setFollow(value) {
    follow = value;
    if (follow && meMarker) map.setCenter(meMarker.getPosition());
  }

  function init() {
    if (typeof Tmapv2 === 'undefined' || !Tmapv2.Map) {
      FlutterMap.postMessage('error:Tmapv2 스크립트를 불러오지 못했습니다 (앱키 확인)');
      return;
    }
    var first = STOPS.length ? STOPS[0] : { lat: 37.5665, lng: 126.9780 };
    map = new Tmapv2.Map('map', {
      center: new Tmapv2.LatLng(first.lat, first.lng),
      width: '100%',
      height: '100%',
      zoom: 17,
      zoomControl: false,
      httpsMode: true
    });

    drawCourseLines();
    drawStops();

    // 사용자가 지도를 끌면 따라가기를 끕니다. (다시 켜는 버튼은 앱 화면에 있음)
    try {
      map.addListener('dragstart', function () {
        if (follow) {
          follow = false;
          FlutterMap.postMessage('userMoved');
        }
      });
    } catch (e) {}

    FlutterMap.postMessage('ready');
  }

  window.onload = function () {
    try { init(); } catch (e) { FlutterMap.postMessage('error:' + e.message); }
  };
</script>
</body>
</html>
''';
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return ColoredBox(
        color: _background,
        child: Center(
          child: Text(_error!,
              style: const TextStyle(fontSize: 14, color: AppColors.textSecondary)),
        ),
      );
    }

    return Stack(
      children: [
        Positioned.fill(
          child: _frame != null
              ? _frame!.view
              : WebViewWidget(
            controller: _controller!,
            gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
              Factory<OneSequenceGestureRecognizer>(
                  () => EagerGestureRecognizer()),
            },
          ),
        ),
        if (!_isReady)
          const Positioned.fill(
            child: ColoredBox(
              color: _background,
              child: Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.2, color: _primary),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
