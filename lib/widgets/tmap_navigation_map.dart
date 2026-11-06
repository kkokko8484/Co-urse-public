import 'dart:convert';
import '../app_colors.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../config/api_keys.dart';
import 'tmap_route_map.dart';

/// [TmapNavigationMap] 을 바깥(안내 화면)에서 조작하는 컨트롤러.
/// 지도가 아직 준비되지 않았을 때 보낸 명령은 준비된 뒤에 실행됩니다.
class TmapNavigationMapController {
  _TmapNavigationMapState? _state;

  /// 지도에 그릴 현재 구간 경로. 각 좌표는 (경도, 위도) 입니다.
  void setRoute(List<(double, double)> path) {
    final data = jsonEncode(path.map((p) => [p.$1, p.$2]).toList());
    _state?._run('setRoute($data)');
  }

  /// 내 위치 점을 옮깁니다. [heading] 은 진행 방향(도, 북쪽 0), 모르면 null.
  void updateMe(double lat, double lng, double? heading) {
    _state?._run('updateMe($lat, $lng, ${heading ?? 'null'})');
  }

  /// true 면 지도가 내 위치를 따라 움직입니다.
  void setFollow(bool follow) {
    _state?._run('setFollow($follow)');
  }

  /// 핀 모양을 바꿉니다. [selected] 는 고른 핀 번호(없으면 null),
  /// [visited] 는 이미 도착한 핀 번호들(회색 + 체크).
  void setStopStates({int? selected, Set<int> visited = const {}}) {
    _state?._run(
        'setStopStates(${selected ?? 'null'}, ${jsonEncode(visited.toList())})');
  }

  /// 따라가기를 끄고 해당 핀으로 지도를 옮깁니다.
  void focusStop(int number) {
    _state?._run('focusStop($number)');
  }

  /// 따라가기를 끄고 해당 좌표로 지도를 옮깁니다.
  void focusPoint(double lat, double lng) {
    _state?._run('focusPoint($lat, $lng)');
  }

  /// 출발점 핀을 찍습니다. null 이면 지웁니다.
  void setStart(double? lat, double? lng) {
    _state?._run(lat == null || lng == null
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

  const TmapNavigationMap({
    super.key,
    required this.controller,
    required this.stops,
    this.courseLines = const [],
    this.onUserMoved,
    this.onStopTapped,
  });

  @override
  State<TmapNavigationMap> createState() => _TmapNavigationMapState();
}

class _TmapNavigationMapState extends State<TmapNavigationMap> {
  static const _background = Color(0xFFF3EFE8);
  static const _primary = AppColors.primary;

  late final WebViewController _controller;
  final List<String> _pending = [];
  bool _isReady = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.controller._state = this;

    if (ApiKeys.tmapAppKey.isEmpty) {
      _error = 'TMAP 키가 없어 지도를 표시할 수 없어요.';
      return;
    }

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(_background)
      ..addJavaScriptChannel('FlutterMap', onMessageReceived: _onMessage)
      ..setOnConsoleMessage((message) {
        if (message.level == JavaScriptLogLevel.error) {
          debugPrint('TMAP 안내 지도 콘솔: ${message.message}');
        }
      })
      ..loadHtmlString(_buildHtml(), baseUrl: 'https://localhost/');
  }

  @override
  void dispose() {
    if (widget.controller._state == this) widget.controller._state = null;
    super.dispose();
  }

  void _run(String script) {
    if (_error != null) return;
    if (!_isReady) {
      _pending.add(script);
      return;
    }
    _controller.runJavaScript(script).catchError((Object e) {
      debugPrint('TMAP 안내 지도 명령 실패: $e');
    });
  }

  void _onMessage(JavaScriptMessage message) {
    final text = message.message;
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
  var map = null;
  var routeLines = [];
  var meMarker = null;
  var follow = true;

  var stopMarkers = [];
  var selectedStop = null;
  var visitedStops = [];
  var lastTapAt = 0;

  // 번호 핀. 고른 핀은 크게, 도착한 핀은 회색 + 체크로 그립니다.
  function pinSize(n) { return n === selectedStop ? 48 : 36; }

  function pinIcon(n) {
    var size = pinSize(n);
    var visited = visitedStops.indexOf(n) >= 0;
    var fill = visited && n !== selectedStop ? '#B8BAC2' : '#FF8848';
    var label = visited && n !== selectedStop ? '✓' : String(n);
    var r = size / 2 - 2.5;
    var svg =
      '<svg xmlns="http://www.w3.org/2000/svg" width="' + size + '" height="' + size + '" viewBox="0 0 ' + size + ' ' + size + '">' +
      '<circle cx="' + size / 2 + '" cy="' + size / 2 + '" r="' + r + '" fill="' + fill + '" stroke="#FFFFFF" stroke-width="3"/>' +
      '<text x="' + size / 2 + '" y="' + (size / 2 + size * 0.15) + '" text-anchor="middle" font-family="sans-serif" font-size="' + Math.round(size * 0.42) + '" font-weight="900" fill="#FFFFFF">' + label + '</text>' +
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

  // 초록색 "출발" 핀
  var startMarker = null;
  function setStart(lat, lng) {
    if (startMarker) startMarker.setMap(null);
    startMarker = null;
    if (lat === null || lng === null) return;
    var svg =
      '<svg xmlns="http://www.w3.org/2000/svg" width="44" height="26" viewBox="0 0 44 26">' +
      '<rect x="1.5" y="1.5" width="41" height="23" rx="11.5" fill="#299D8A" stroke="#FFFFFF" stroke-width="3"/>' +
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

  // 파란 내 위치 점. 진행 방향을 알면 화살표를 함께 그립니다.
  function meIcon(heading) {
    var arrow = heading === null ? '' :
      '<g transform="rotate(' + heading + ' 22 22)"><path d="M22 3 L29 15 L15 15 Z" fill="#2F6BFF"/></g>';
    var svg =
      '<svg xmlns="http://www.w3.org/2000/svg" width="44" height="44" viewBox="0 0 44 44">' +
      '<circle cx="22" cy="22" r="17" fill="#2F6BFF" fill-opacity="0.15"/>' + arrow +
      '<circle cx="22" cy="22" r="8" fill="#2F6BFF" stroke="#FFFFFF" stroke-width="3"/>' +
      '</svg>';
    return 'data:image/svg+xml;charset=UTF-8,' + encodeURIComponent(svg);
  }

  function setRoute(points) {
    routeLines.forEach(function (line) { line.setMap(null); });
    routeLines = [];
    if (!points || points.length < 2) return;
    var path = points.map(function (p) { return new Tmapv2.LatLng(p[1], p[0]); });
    routeLines.push(new Tmapv2.Polyline({ path: path, strokeColor: '#FFFFFF', strokeWeight: 10, map: map }));
    routeLines.push(new Tmapv2.Polyline({ path: path, strokeColor: '#FF8848', strokeWeight: 6, map: map }));
  }

  // 1 → 2 → 3 전체 코스. 지도를 만들 때 한 번만, 현재 구간 경로보다 먼저 그려서 아래에 깔립니다.
  function drawCourseLines() {
    COURSE_LINES.forEach(function (points) {
      if (!points || points.length < 2) return;
      var path = points.map(function (p) { return new Tmapv2.LatLng(p[1], p[0]); });
      new Tmapv2.Polyline({ path: path, strokeColor: '#FFFFFF', strokeWeight: 8, map: map });
      new Tmapv2.Polyline({ path: path, strokeColor: '#FFC4A3', strokeWeight: 5, map: map });
    });
  }

  function updateMe(lat, lng, heading) {
    var pos = new Tmapv2.LatLng(lat, lng);
    // 마커를 다시 만들면 깜빡이므로 가능하면 위치/아이콘만 바꿉니다.
    if (meMarker && meMarker.setPosition && meMarker.setIcon) {
      meMarker.setPosition(pos);
      meMarker.setIcon(meIcon(heading));
      if (follow) map.setCenter(pos);
      return;
    }
    if (meMarker) meMarker.setMap(null);
    meMarker = new Tmapv2.Marker({
      position: pos,
      icon: meIcon(heading),
      iconSize: new Tmapv2.Size(44, 44),
      anchor: 'center',
      map: map
    });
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
          child: WebViewWidget(
            controller: _controller,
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
