import 'dart:async';
import '../app_colors.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../config/api_keys.dart';

/// 지도에 찍을 장소 하나
class TmapMapStop {
  final int number; // 핀에 표시할 번호 (1, 2, 3 ...)
  final String name;
  final double lat; // 위도
  final double lng; // 경도

  const TmapMapStop({
    required this.number,
    required this.name,
    required this.lat,
    required this.lng,
  });

  Map<String, dynamic> toJson() => {'n': number, 'name': name, 'lat': lat, 'lng': lng};
}

/// TMAP 웹 지도(JavaScript SDK v2)를 WebView 로 띄워
/// 번호 핀과 실제 도보 경로 선을 그리는 위젯입니다.
///
/// 키가 없거나 지도 로딩에 실패하면 [fallback] 위젯을 대신 보여줍니다.
class TmapRouteMap extends StatefulWidget {
  final List<TmapMapStop> stops;

  /// 구간별 경로 좌표. 각 좌표는 (경도, 위도) 입니다.
  final List<List<(double, double)>> routes;
  final double height;
  final Widget fallback;

  const TmapRouteMap({
    super.key,
    required this.stops,
    required this.routes,
    required this.fallback,
    this.height = 258,
  });

  @override
  State<TmapRouteMap> createState() => _TmapRouteMapState();
}

class _TmapRouteMapState extends State<TmapRouteMap> {
  static const _background = Color(0xFFF3EFE8);
  static const _primary = AppColors.primary;

  WebViewController? _controller;
  Timer? _timeout;
  bool _isReady = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (ApiKeys.tmapAppKey.isEmpty || widget.stops.isEmpty) {
      _failed = true;
      return;
    }

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(_background)
      ..addJavaScriptChannel('FlutterMap', onMessageReceived: _onMessage)
    // 지도 안에서 난 JavaScript 경고/오류를 터미널에 출력합니다. (문제 확인용)
      ..setOnConsoleMessage((message) {
        if (message.level == JavaScriptLogLevel.error ||
            message.level == JavaScriptLogLevel.warning) {
          debugPrint('TMAP 지도 콘솔[${message.level.name}]: ${message.message}');
        }
      })
    // 지도 타일 같은 리소스를 불러오지 못하면 그 주소를 출력합니다. (문제 확인용)
      ..setNavigationDelegate(NavigationDelegate(
        onWebResourceError: (error) {
          debugPrint('TMAP 지도 리소스 오류: ${error.errorCode} ${error.description} ${error.url ?? ''}');
        },
      ))
      ..loadHtmlString(_buildHtml(), baseUrl: 'https://localhost/');

    // 15초 안에 지도가 준비되지 않으면 기존 그림 지도로 대체합니다.
    _timeout = Timer(const Duration(seconds: 15), () {
      if (!_isReady) _fail('지도 로딩 시간 초과');
    });
  }

  @override
  void dispose() {
    _timeout?.cancel();
    super.dispose();
  }

  void _onMessage(JavaScriptMessage message) {
    final text = message.message;
    if (text == 'ready') {
      _timeout?.cancel();
      if (mounted) setState(() => _isReady = true);
    } else if (text.startsWith('error:')) {
      _fail(text.substring(6));
    } else {
      debugPrint('TMAP 지도: $text');
    }
  }

  void _fail(String reason) {
    debugPrint('TMAP 지도 오류: $reason');
    _timeout?.cancel();
    if (mounted && !_failed) setState(() => _failed = true);
  }

  String _buildHtml() {
    final data = jsonEncode({
      'stops': widget.stops.map((s) => s.toJson()).toList(),
      'routes': widget.routes
          .where((r) => r.length >= 2)
          .map((r) => r.map((p) => [p.$1, p.$2]).toList())
          .toList(),
    }).replaceAll('</', '<\\/');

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
  var DATA = $data;

  // 앱 디자인과 같은 주황색 번호 핀 (SVG)
  function pinIcon(n) {
    var svg =
      '<svg xmlns="http://www.w3.org/2000/svg" width="36" height="36" viewBox="0 0 36 36">' +
      '<circle cx="18" cy="18" r="15.5" fill="#FF8848" stroke="#FFFFFF" stroke-width="3"/>' +
      '<text x="18" y="23.5" text-anchor="middle" font-family="sans-serif" font-size="15" font-weight="900" fill="#FFFFFF">' + n + '</text>' +
      '</svg>';
    return 'data:image/svg+xml;charset=UTF-8,' + encodeURIComponent(svg);
  }

  function init() {
    if (typeof Tmapv2 === 'undefined' || !Tmapv2.Map) {
      FlutterMap.postMessage('error:Tmapv2 스크립트를 불러오지 못했습니다 (앱키 확인)');
      return;
    }

    var first = DATA.stops[0];
    var map = new Tmapv2.Map('map', {
      center: new Tmapv2.LatLng(first.lat, first.lng),
      width: '100%',
      height: '100%',
      zoom: 16,
      zoomControl: false,
      // 지도 타일(배경 지도 그림)을 https 로 불러옵니다.
      // 이 옵션이 없으면 타일을 http 로 요청해서 안드로이드 WebView 가 차단하고,
      // 배경이 회색 + TMAP 워터마크로만 보입니다.
      httpsMode: true
    });

    var bounds = new Tmapv2.LatLngBounds();

    // 실제 도보 경로 선: 흰 테두리 + 주황 선
    DATA.routes.forEach(function (route) {
      var path = route.map(function (p) { return new Tmapv2.LatLng(p[1], p[0]); });
      new Tmapv2.Polyline({ path: path, strokeColor: '#FFFFFF', strokeWeight: 9, map: map });
      new Tmapv2.Polyline({ path: path, strokeColor: '#FF8848', strokeWeight: 5, map: map });
      path.forEach(function (ll) { bounds.extend(ll); });
    });

    // 번호 핀
    DATA.stops.forEach(function (s) {
      var pos = new Tmapv2.LatLng(s.lat, s.lng);
      bounds.extend(pos);
      new Tmapv2.Marker({
        position: pos,
        icon: pinIcon(s.n),
        iconSize: new Tmapv2.Size(36, 36),
        anchor: 'center',
        title: s.name,
        map: map
      });
    });

    // 모든 장소와 경로가 한 화면에 들어오도록 맞춥니다.
    if (DATA.stops.length > 1) {
      try {
        map.fitBounds(bounds, { left: 40, top: 40, right: 40, bottom: 40 });
      } catch (e) {
        map.fitBounds(bounds);
      }
    }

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
    if (_failed || _controller == null) return widget.fallback;

    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: Stack(
        children: [
          Positioned.fill(
            child: WebViewWidget(
              controller: _controller!,
              // 화면 스크롤 안에 있어도 지도 드래그/확대가 지도에 먼저 전달되도록 합니다.
              gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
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
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: _primary),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}