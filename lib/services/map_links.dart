import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// 지도 앱 링크 (2026-12-07, docs/specs/reservation.md).
/// 예약은 가게가 쓰는 네이버 예약·카카오 예약에서 한다: 우리 앱은 그 가게 페이지를 바로 열어 준다.
/// - 네이버 지도: 앱이 있으면 앱(nmap://search), 없거나 웹 버전이면 웹(map.naver.com)으로 가게를 찾는다.
///   네이버 지도 가게 페이지에 [예약] 버튼이 있으면 거기서 예약한다.
/// - 카카오맵: 저장된 가게 링크(place.map.kakao.com)가 있으면 그것, 없으면 이름(+좌표)으로 찾는다.
class MapLinks {
  MapLinks._();

  /// 네이버 지도 앱 링크가 요구하는 우리 앱 이름 (안드로이드 패키지 이름)
  static const String appName = 'com.example.course_app';

  /// 네이버·카카오에서 찾을 말: 가게 이름 + 구 (같은 이름의 다른 동네 가게를 줄인다)
  /// [address]는 "서울 종로구 사직동 1-1"처럼 시·구로 시작하는 주소. 모르면 이름만.
  static String searchQuery(String name, [String address = '']) {
    final trimmed = name.trim();
    final parts = address.trim().split(RegExp(r'\s+'));
    final district = parts.length >= 2 && RegExp(r'(구|시|군)$').hasMatch(parts[1]) ? parts[1] : '';
    if (district.isEmpty || trimmed.contains(district)) return trimmed;
    return '$trimmed $district';
  }

  /// 네이버 지도 앱에서 찾기
  static Uri naverApp(String query) => Uri(
        scheme: 'nmap',
        host: 'search',
        queryParameters: {'query': query, 'appname': appName},
      );

  /// 네이버 지도 웹에서 찾기 (폰 브라우저면 모바일 화면으로 넘어간다)
  static Uri naverWeb(String query) => Uri.https('map.naver.com', '/p/search/$query');

  /// 카카오맵 가게 페이지. 저장된 링크가 없으면 좌표가 있으면 그 자리, 없으면 이름으로 찾기
  static Uri kakao({required String name, String placeUrl = '', double? lat, double? lng}) {
    final saved = Uri.tryParse(placeUrl);
    if (placeUrl.isNotEmpty && saved != null && saved.hasScheme) return saved;
    final label = Uri.encodeComponent(name.replaceAll(',', ' '));
    if (lat != null && lng != null) return Uri.parse('https://map.kakao.com/link/map/$label,$lat,$lng');
    return Uri.parse('https://map.kakao.com/link/search/$label');
  }

  /// 네이버 지도로 가게 찾기: 앱 → 웹 순서. 열었으면 true
  static Future<bool> openNaver(String query, {Future<bool> Function(Uri uri, LaunchMode mode)? launcher}) async {
    final launch = launcher ?? ((uri, mode) => launchUrl(uri, mode: mode));
    if (!kIsWeb) {
      try {
        if (await launch(naverApp(query), LaunchMode.externalApplication)) return true;
      } catch (e) {
        debugPrint('네이버 지도 앱 열기 실패: $e');
      }
    }
    try {
      return await launch(naverWeb(query), LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('네이버 지도 웹 열기 실패: $e');
      return false;
    }
  }
}
