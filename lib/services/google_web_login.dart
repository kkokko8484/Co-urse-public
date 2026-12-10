import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'screen_restore.dart' show BrowserStorage, RestoreStorage;

/// 웹 구글 로그인 '로그인 중' 표시 (2026-12-09).
///
/// 폰 브라우저(아이폰·안드로이드)는 구글 로그인을 이 탭에서 한다: 이 탭이 구글 로그인 화면에 갔다가 돌아온다 (리디렉션).
/// 전에는 팝업(아이폰 사파리는 새 탭)이었는데, 그 사이 사파리가 이 앱 탭을 버렸다가 다시 열면 Firebase가 팝업이 돌려준
/// 결과를 받을 길이 없어서 로그인이 안 된 채 돌아왔다. 리디렉션은 돌아온 페이지가 결과를 받는다: Firebase가 페이지를 열 때
/// 로그인을 끝내 두고, AuthService.finishGoogleRedirect가 회원 문서·가입 마무리를 잇는다 (screens/kakao_login_resume.dart).
/// 이렇게 하려면 Firebase authDomain이 앱 주소(web.app)와 같아야 한다 (firebase_options.dart).
/// 컴퓨터 브라우저는 지금처럼 팝업이다 (보던 화면에서 하던 일이 바로 이어진다).
///
/// 로그인 화면(창)으로 가기 직전에 이 탭(sessionStorage)에 '구글 로그인 중'과 그때 계정을 적어 두고, 페이지가 다시 열리면
/// - 이 탭에서 구글에 다녀온 것이면: 로그인 전 계정으로 보던 화면을 로그인한 계정으로 되살린다 (splash_screen.dart)
/// - 로그인을 못 마치고 돌아왔거나 팝업 결과를 놓쳤으면: 로그인을 다시 눌러 달라고 알린다
class GoogleWebLogin {
  GoogleWebLogin._();

  static const String pendingKey = 'course_app.google_login';

  /// 이보다 오래된 표시는 버린다
  static const Duration maxAge = Duration(minutes: 10);

  @visibleForTesting
  static RestoreStorage storage = const BrowserStorage();

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// 이 탭에서 구글 로그인 화면에 다녀올지 (폰 브라우저). 아니면 팝업
  static bool get useRedirect => kIsWeb && redirectOn(defaultTargetPlatform);

  /// 폰·태블릿(아이폰·아이패드·안드로이드)이면 true. 웹의 defaultTargetPlatform은 브라우저가 알려 준 기기다
  /// (아이패드가 '데스크톱 웹사이트'로 열어도 터치 화면이면 Flutter가 iOS로 본다)
  @visibleForTesting
  static bool redirectOn(TargetPlatform platform) =>
      platform == TargetPlatform.iOS || platform == TargetPlatform.android;

  /// 구글 로그인 창(화면)으로 가기 직전에 부른다 (기다리지 않고 바로 적으므로 팝업은 여전히 누른 그 순간에 열린다).
  /// [redirect]: 이 탭에서 구글에 다녀온다. [fromUid]: 지금 계정 (로그인 전이면 빈 글자, 모임 게스트면 게스트 uid)
  static void markPending({bool redirect = false, String fromUid = ''}) => storage.write(
        pendingKey,
        jsonEncode({
          'at': clock().millisecondsSinceEpoch,
          if (redirect) 'redirect': true,
          'from': fromUid,
        }),
        session: true,
      );

  /// 로그인 창이 끝났을 때(로그인·취소·실패), 다른 방법으로 로그인을 시작할 때 지운다
  static void clearPending() => storage.write(pendingKey, null, session: true);

  /// 남은 표시 (지우지 않는다). 없거나, 10분이 지났거나, 읽을 수 없으면 null
  static GoogleLoginPending? peek() {
    final text = storage.read(pendingKey, session: true);
    if (text == null) return null;
    try {
      final json = jsonDecode(text);
      if (json is! Map || json['at'] is! num) return null;
      final age = clock().difference(DateTime.fromMillisecondsSinceEpoch((json['at'] as num).toInt()));
      if (age.isNegative || age > maxAge) return null;
      return GoogleLoginPending(
        redirect: json['redirect'] == true,
        fromUid: json['from'] is String ? json['from'] as String : '',
      );
    } catch (_) {
      return null;
    }
  }

  /// 앱을 켤 때 한 번: 남은 표시를 꺼내고 지운다 (screens/kakao_login_resume.dart)
  static GoogleLoginPending? take() {
    final pending = peek();
    clearPending();
    return pending;
  }

  /// 되살릴 화면을 [savedUid] 계정으로 적었고, 그 계정에서 이 탭으로 구글 로그인 화면에 다녀왔으면 true.
  /// 그러면 계정이 로그인한 계정으로 바뀌었어도 보던 화면을 되살린다 (splash_screen.dart)
  static bool cameBackFrom(String savedUid) {
    final pending = peek();
    return pending != null && pending.redirect && pending.fromUid == savedUid;
  }
}

/// 남은 '구글 로그인 중' 표시
class GoogleLoginPending {
  /// 이 탭에서 구글 로그인 화면에 다녀왔다 (아니면 팝업)
  final bool redirect;

  /// 로그인을 누를 때 계정 (로그인 전이면 빈 글자)
  final String fromUid;

  const GoogleLoginPending({required this.redirect, required this.fromUid});
}
