/// 웹(아이폰 사파리 등)에서만 쓰는 브라우저 기능. 앱(안드로이드·iOS)에서는 아무 일도 하지 않는 빈 구현을 쓴다.
/// - 로그인 팝업 (카카오 로그인: 카카오 SDK가 웹 로그인을 지원하지 않아 직접 연다)
/// - 지도 HTML을 iframe으로 띄우기 (webview_flutter가 웹에서 JavaScript 주고받기를 못 해서)
///   - 그 위에 그린 버튼은 [AboveFrame]으로 감싸야 눌린다
/// - 주소창 바꾸기 (초대 링크로 열렸을 때 ?invite=를 지우기)
library;

export 'web_bridge_stub.dart' if (dart.library.js_interop) 'web_bridge_web.dart';

/// 웹 버전이 올라가는 주소 (Firebase Hosting). 초대 링크가 이 주소로 간다.
const webAppUrl = 'https://course-80961.web.app';
