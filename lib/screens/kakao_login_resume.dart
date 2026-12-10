import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../services/google_web_login.dart';
import '../services/kakao_web_login.dart';
import 'sign_up_flow.dart';

/// 웹: 카카오 로그인 창에 간 사이 사파리가 이 탭을 다시 열었으면, 로그인을 마저 끝내고 가입 마무리까지 잇는다
/// (2026-12-09, services/kakao_web_login.dart). 앱을 켤 때 홈(또는 되살린 화면)이 올라온 뒤 한 번 부른다.
/// 홈을 올리기 전에 부르면 가입 마무리 화면이 스플래시를 바꾸는 홈에 밀려날 수 있다.
/// 구글도 같다: 폰 브라우저는 이 탭에서 구글 로그인 화면에 다녀오므로 돌아온 페이지가 로그인을 마저 끝낸다.
/// 로그인을 못 마치고 돌아왔거나, 컴퓨터 팝업에 간 사이 다시 열렸으면 다시 눌러 달라고 알린다 (google_web_login.dart).
class KakaoLoginResume {
  KakaoLoginResume._();

  static bool _started = false;

  /// 테스트에서 끈다 (웹에서만 켠다)
  @visibleForTesting
  static bool enabled = kIsWeb;

  static Future<void> start(GlobalKey<NavigatorState> navigatorKey) async {
    if (!enabled || _started) return;
    _started = true;
    unawaited(_resumeGoogle(navigatorKey));

    final bool? isNew;
    try {
      isNew = await AuthService().resumeKakaoWebLogin();
    } catch (e) {
      debugPrint('카카오 로그인 이어 받기 실패: $e');
      final context = navigatorKey.currentContext;
      if (context != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('카카오 로그인을 마치지 못했어요. 로그인을 다시 눌러 주세요.')),
        );
      }
      return;
    }
    if (isNew == null) return;

    final context = navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('카카오 로그인을 마저 끝냈어요')),
    );
    // 실명·취향이 없으면(처음 가입 등) 가입 마무리를 띄운다. 그만두면 로그아웃된다 (sign_up_flow.dart)
    await completeSignUp(context);
  }

  /// 이 탭에서 구글 로그인 화면에 다녀왔으면 로그인을 마저 끝내고(회원 문서) 가입 마무리까지 잇는다.
  /// 마치지 못하고 돌아왔거나 팝업 결과를 놓쳤으면, 로그인이 안 된 채 돌아온 것을 알린다.
  static Future<void> _resumeGoogle(GlobalKey<NavigatorState> navigatorKey) async {
    final pending = GoogleWebLogin.take();
    // 표시가 10분을 넘겨 없어졌어도 Firebase가 받아 둔 결과는 받는다 (없으면 바로 null)
    final bool? isNew;
    try {
      isNew = await AuthService().finishGoogleRedirect();
    } on FirebaseAuthException catch (e) {
      debugPrint('구글 로그인 이어 받기 실패: ${e.code}');
      final message = AuthService.googleErrorMessage(e.code);
      if (message != null) _showSnack(navigatorKey, message);
      return;
    } catch (e) {
      debugPrint('구글 로그인 이어 받기 실패: $e');
      _showSnack(navigatorKey, '구글 로그인을 마치지 못했어요. 로그인을 다시 눌러 주세요.');
      return;
    }
    if (isNew != null) {
      final context = navigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      // 처음 가입이면 이어지는 가입 마무리가 안내한다
      if (!isNew) _showSnack(navigatorKey, '로그인되었습니다.');
      // 실명·취향이 없으면(처음 가입 등) 가입 마무리를 띄운다. 그만두면 로그아웃된다 (sign_up_flow.dart)
      await completeSignUp(context);
      return;
    }
    if (pending == null) return;
    // 다시 열린 뒤 로그인 상태가 돌아올 때까지 잠깐 기다린다 (그사이 회원 로그인이 돼 있으면 알릴 것이 없다)
    User? user;
    try {
      user = await FirebaseAuth.instance.authStateChanges().first.timeout(const Duration(seconds: 6));
    } catch (_) {
      user = FirebaseAuth.instance.currentUser;
    }
    if (user != null && !user.isAnonymous) return;
    // 그 뒤에 카카오 로그인을 눌렀으면 그쪽을 이어 받으므로 구글 얘기는 하지 않는다
    if (KakaoWebLogin.pending() != null) return;
    _showSnack(navigatorKey, '구글 로그인을 마치지 못했어요. 로그인을 다시 눌러 주세요.');
  }

  static void _showSnack(GlobalKey<NavigatorState> navigatorKey, String message) {
    final context = navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}
