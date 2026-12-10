import 'package:flutter/widgets.dart';

/// 앱(안드로이드·iOS)용 빈 구현. 웹 구현은 web_bridge_web.dart.

/// 로그인 팝업을 열고 돌아온 주소의 값들(code, state, error)을 돌려준다. 앱에서는 쓰지 않는다.
/// [sameTabKey]: 팝업을 못 열면 이 탭에서 로그인 창으로 간다 (웹 구현 참고).
Future<Map<String, String>?> openLoginPopup(String url, {required String resultKey, String? sameTabKey}) =>
    throw UnsupportedError('웹에서만 쓰는 기능입니다.');

/// 주소창만 바꾼다(새로 불러오지 않음). 앱에서는 아무 일도 하지 않는다.
void replaceBrowserUrl(String url) {}

/// 웹 페이지 주소의 origin (예: https://course-80961.web.app). 앱에서는 빈 문자열.
String get browserOrigin => '';

/// 카카오톡 안 브라우저(링크를 카톡에서 눌러 열린 창)인지. 구글은 이런 창에서 로그인을 막는다. 앱에서는 false.
bool get inKakaoTalkBrowser => false;

/// 카카오톡 안 브라우저에서 지금 페이지(또는 [url])를 기본 브라우저(사파리 등)로 다시 연다. 앱에서는 아무 일도 하지 않는다.
void openOutsideKakaoTalk({String? url}) {}

/// 브라우저 userAgent (열린 곳에 맞춘 위치 안내용). 앱에서는 빈 문자열.
String get browserUserAgent => '';

/// 지금 페이지 주소 전체. 앱에서는 빈 문자열.
String get browserHref => '';

/// 안드로이드 앱 안 브라우저에서 지금 페이지를 크롬으로 다시 연다. 앱에서는 아무 일도 하지 않는다.
void openInChrome() {}

/// 브라우저 저장소에서 읽는다 ([session]이면 이 탭의 sessionStorage, 아니면 localStorage). 앱에서는 늘 null.
String? webStorageRead(String key, {bool session = true}) => null;

/// 브라우저 저장소에 쓴다 (null이면 지운다). 앱에서는 아무 일도 하지 않는다.
void webStorageWrite(String key, String? value, {bool session = true}) {}

/// 페이지가 가려지거나(다른 탭·앱으로 감) 떠날 때 [callback]을 그 자리에서 부른다. 앱에서는 아무 일도 하지 않는다.
void onPageHidden(void Function() callback) {}

/// 새 버전이 배포됐으면 페이지로 돌아올 때 다시 불러온다 (웹). 앱에서는 아무 일도 하지 않는다.
void reloadWhenNewVersion({required void Function() beforeReload}) {}

/// 아이폰 사파리에 폰 방향(나침반) 권한을 묻는다. 버튼을 누른 그 순간에 불러야 한다. 앱에서는 아무 일도 하지 않는다.
void requestCompassPermission() {}

/// 브라우저가 알려 주는 폰 방향 이벤트 (웹 나침반). 앱에서는 센서를 직접 읽으므로 쓰지 않는다 (빈 스트림).
Stream<({double? iosHeading, double? alpha, double? beta, double? gamma, bool absolute, double screenAngle})>
    webOrientationEvents() => const Stream.empty();

/// 웹에서 지도 iframe 위 버튼이 눌리게 하는 받침. 앱에서는 [child] 그대로다.
class AboveFrame extends StatelessWidget {
  const AboveFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// HTML 한 장을 iframe으로 띄운 지도 틀. 앱에서는 쓰지 않는다.
class HtmlFrame {
  HtmlFrame({required String html, required void Function(String message) onMessage}) {
    throw UnsupportedError('웹에서만 쓰는 기능입니다.');
  }

  Widget get view => throw UnsupportedError('웹에서만 쓰는 기능입니다.');

  set acceptsTouch(bool value) {}

  void run(String script) {}

  void dispose() {}
}
