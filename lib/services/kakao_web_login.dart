import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'screen_restore.dart' show BrowserStorage, RestoreStorage;

/// 웹 카카오 로그인 이어 받기 (2026-12-09).
///
/// 아이폰 사파리는 카카오 로그인 창(새 탭)에 가 있는 사이 이 앱 탭을 버렸다가 돌아오면 다시 연다.
/// 그러면 결과를 기다리던 코드가 사라져서, 로그인 창이 돌려준 결과(web/kakao_callback.html이 localStorage에 적는다)를
/// 아무도 읽지 않고 로그인이 풀린 채로 돌아왔다.
/// - 로그인 창을 열기 직전에 '로그인 중'을 적어 둔다 ([markPending]: 확인 값 state + 시각)
/// - 앱이 다시 열렸을 때 10분이 안 된 '로그인 중'이 있으면 결과를 기다렸다가([waitForResult]) 로그인을 마저 끝낸다
///   (AuthService.resumeKakaoWebLogin, screens/kakao_login_resume.dart)
/// - 결과는 확인 값이 같을 때만 쓴다 (다른 로그인 시도의 결과를 쓰지 않게)
class KakaoWebLogin {
  KakaoWebLogin._();

  static const String pendingKey = 'course_app.kakao_login';

  /// 로그인 창이 결과를 적는 곳 (web/kakao_callback.html, openLoginPopup의 resultKey)
  static const String resultKey = 'kakao-login';

  /// 팝업을 못 열어 이 탭에서 로그인 창으로 갔다는 표시 (sessionStorage, openLoginPopup의 sameTabKey).
  /// 돌아오는 페이지(web/kakao_callback.html)가 이 표시를 보면 바로 앱으로 되돌아온다. 두 곳의 이름이 같아야 한다.
  static const String sameTabKey = 'course_app.kakao_same_tab';

  /// 이보다 오래된 '로그인 중'은 버린다 (카카오 인가 코드도 오래 쓰지 못한다)
  static const Duration maxAge = Duration(minutes: 10);

  /// 결과가 왔는지 보는 간격
  static const Duration pollInterval = Duration(milliseconds: 500);

  @visibleForTesting
  static RestoreStorage storage = const BrowserStorage();

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// 로그인 창을 열기 직전에 부른다. 이 탭(sessionStorage)과, 탭을 새로 열어도 남는 localStorage 둘 다 적는다.
  static void markPending(String state) {
    final text = jsonEncode({'state': state, 'at': clock().millisecondsSinceEpoch});
    storage.write(pendingKey, text, session: true);
    storage.write(pendingKey, text, session: false);
  }

  static void clearPending() {
    storage.write(pendingKey, null, session: true);
    storage.write(pendingKey, null, session: false);
  }

  /// '로그인 중'이 [state]일 때만 지운다 (그사이 새로 누른 로그인의 표시는 남긴다)
  static void clearPendingIf(String state) {
    if (pending()?.state == state) clearPending();
  }

  /// 아직 쓸 수 있는 '로그인 중'. 없거나 오래됐으면 null (오래되거나 읽을 수 없는 것은 지운다)
  static ({String state, DateTime at})? pending() {
    final text = storage.read(pendingKey, session: true) ?? storage.read(pendingKey, session: false);
    if (text == null) return null;
    final parsed = _parse(text);
    if (parsed == null || clock().difference(parsed.at) > maxAge) {
      clearPending();
      return null;
    }
    return parsed;
  }

  static ({String state, DateTime at})? _parse(String text) {
    try {
      final json = jsonDecode(text);
      if (json is! Map || json['state'] is! String || json['at'] is! num) return null;
      final state = json['state'] as String;
      if (state.isEmpty) return null;
      return (state: state, at: DateTime.fromMillisecondsSinceEpoch((json['at'] as num).toInt()));
    } catch (_) {
      return null;
    }
  }

  /// 확인 값이 [state]인 결과를 꺼낸다 (꺼내면 지운다). 없거나 다른 로그인의 결과면 null
  static Map<String, String>? takeResult(String state) {
    final text = storage.read(resultKey, session: false);
    if (text == null) return null;
    final Map<String, String> result;
    try {
      final json = jsonDecode(text);
      if (json is! Map) return null;
      result = {
        for (final e in json.entries)
          if (e.value is String) e.key.toString(): e.value as String,
      };
    } catch (_) {
      return null;
    }
    if (result['state'] != state) return null;
    storage.write(resultKey, null, session: false);
    return result;
  }

  /// '로그인 중'([state])의 결과가 올 때까지 기다린다.
  /// 10분이 지나거나, '로그인 중'이 지워지거나 바뀌면(로그인을 새로 누름) null.
  static Future<Map<String, String>?> waitForResult(String state) async {
    while (true) {
      final current = pending();
      if (current == null || current.state != state) return null;
      final result = takeResult(state);
      if (result != null) return result;
      await Future<void>.delayed(pollInterval);
    }
  }
}
