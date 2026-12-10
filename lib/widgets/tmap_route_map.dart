import 'dart:async';
import '../app_colors.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../config/api_keys.dart';
import '../web/web_bridge.dart';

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

  /// 아래쪽에서 다른 화면(예: 둥근 시트)이 덮는 높이. 지도는 그 위에서 끝나서
  /// TMAP 로고·축척이 가려지지 않는다. 덮이는 자리는 지도 바탕색으로 채운다.
  final double coveredBottom;

  /// 위쪽에 떠 있는 버튼(뒤로·공유 등)이 덮는 높이. 번호 핀이 그 아래에 오도록 지도를 맞출 때 위 여백을 늘린다.
  /// (2026-12-05 기기 확인: 탈것 구간으로 장소가 멀리 떨어지면 맨 위 장소 핀이 뒤로 버튼 뒤에 가려졌다)
  final double coveredTop;

  const TmapRouteMap({
    super.key,
    required this.stops,
    required this.routes,
    required this.fallback,
    this.height = 258,
    this.coveredBottom = 0,
    this.coveredTop = 0,
  });

  @override
  State<TmapRouteMap> createState() => _TmapRouteMapState();
}

class _TmapRouteMapState extends State<TmapRouteMap> {
  static const _background = Color(0xFFF3EFE8);
  static const _primary = AppColors.primary;

  WebViewController? _controller;
  // 웹(아이폰 사파리 등)에서는 WebView 대신 iframe으로 띄운다 (lib/web/web_bridge.dart)
  HtmlFrame? _frame;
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
    _start(first: true);
  }

  /// 지도 페이지를 (다시) 띄운다. [first]면 initState 안이라 setState를 부르지 않는다.
  void _start({bool first = false}) {
    _timeout?.cancel();
    if (kIsWeb) {
      final old = _frame;
      _frame = HtmlFrame(html: _buildHtml(), onMessage: _onText);
      old?.dispose();
      if (!first && mounted) setState(() {});
    } else {
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(_background)
      ..addJavaScriptChannel('FlutterMap', onMessageReceived: (m) => _onText(m.message))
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
    }

    // 15초 안에 지도가 준비되지 않으면 한 번 더 띄워 보고, 그래도 안 되면 [fallback]
    _timeout = Timer(const Duration(seconds: 15), () {
      if (!_isReady) _fail('지도 로딩 시간 초과');
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 웹: 이 화면 위에 메뉴·대화상자가 떠 있으면 지도(iframe)가 터치를 가져가지 않게 한다
    // (2026-12-09, 일정 상세의 더보기 메뉴가 지도 위에 열려 안 눌렸다. 지도 위 버튼은 AboveFrame으로 감싼다)
    _frame?.acceptsTouch = ModalRoute.isCurrentOf(context) ?? true;
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _frame?.dispose();
    super.dispose();
  }

  void _onText(String text) {
    if (text == 'ready') {
      _timeout?.cancel();
      if (mounted) setState(() => _isReady = true);
    } else if (text.startsWith('error:')) {
      _fail(text.substring(6));
    } else if (text.startsWith('log:')) {
      debugPrint('TMAP 지도 페이지 스크립트 오류(무시): ${text.substring(4)}');
    } else {
      debugPrint('TMAP 지도: $text');
    }
  }

  /// 이번 화면에서 지도를 다시 띄워 본 횟수 (한 번은 저절로 다시 해 본다)
  int _retries = 0;

  void _fail(String reason) {
    debugPrint('TMAP 지도 오류: $reason');
    _timeout?.cancel();
    if (!mounted || _failed || _isReady) return;
    // 2026-12-10: 아이폰에서 잠깐 그림 지도가 떴다가 다시 들어오면 괜찮았다 → 처음 실패는 한 번 더 띄워 본다
    if (_retries < 1) {
      _retries++;
      _start();
      return;
    }
    setState(() => _failed = true);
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

    // 지도 맞춤 위 여백: 번호 핀(반지름 18)이 떠 있는 버튼보다 4 아래에서 시작하게 (버튼이 없으면 40)
    final topPadding = widget.coveredTop + 22 > 40 ? (widget.coveredTop + 22).round() : 40;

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
  // 2026-12-10: 예전엔 페이지 안의 어떤 스크립트 오류든 지도 실패로 보고 그림 지도로 바꿨다 (아이폰에서 지도가 이미 떴는데도
  // TMAP 내부 오류 하나로 바뀐 적이 있다). 이제 오류는 기록만 하고, 실패는 init()이 못 끝냈을 때(아래 error:)와 시간 초과로만 정한다.
  window.onerror = function (msg, src, line) {
    try { FlutterMap.postMessage('log:' + msg + ' (line ' + line + ')'); } catch (e) {}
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
        map.fitBounds(bounds, { left: 40, top: $topPadding, right: 40, bottom: 40 });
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
    if (_failed || (_controller == null && _frame == null)) return widget.fallback;

    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: Stack(
        children: [
          const Positioned.fill(child: ColoredBox(color: _background)),
          Positioned(
            left: 0,
            top: 0,
            right: 0,
            bottom: widget.coveredBottom,
            child: _frame != null
                ? _frame!.view
                : WebViewWidget(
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