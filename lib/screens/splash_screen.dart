import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../services/google_web_login.dart';
import '../services/push_service.dart';
import '../services/screen_restore.dart';
import 'home_screen.dart';
import 'kakao_login_resume.dart';
import 'screen_restorer.dart';

/// 앱 실행 시 가장 먼저 보여지는 스플래시 화면
/// (첨부된 마지막 이미지: 오렌지 배경 + "Co:urse" 로고)
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  /// 1.8초 뒤 홈으로. 화면이 먼저 닫히면 취소한다 (닫힌 뒤에 홈으로 넘어가지 않게, 테스트가 끝날 때도).
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // 웹: 사파리가 페이지를 다시 연 것이면(다른 탭·앱에 다녀오는 사이) 보던 화면으로 바로 돌아간다 (services/screen_restore.dart)
    final saved = ScreenRestore.instance.take();
    if (saved != null) {
      _restore(saved);
      return;
    }
    _timer = Timer(const Duration(milliseconds: 1800), _openHome);
  }

  void _openHome() {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const HomeScreen()),
    );
    _resumeKakaoLogin();
  }

  /// 웹: 카카오 로그인 창에 간 사이 탭이 다시 열렸으면 로그인을 마저 끝낸다 (홈이 올라온 뒤에, kakao_login_resume.dart)
  static void _resumeKakaoLogin() => unawaited(KakaoLoginResume.start(PushService.navigatorKey));

  /// 로그인 상태를 되찾은 뒤(웹은 잠깐 걸린다) 같은 계정이면 홈을 깔고 그 위에 보던 화면들을 다시 쌓는다.
  /// 이 탭에서 구글 로그인 화면에 다녀온 것이면(폰 브라우저, google_web_login.dart) 보던 화면을 연 계정에서 로그인한
  /// 계정으로 바뀐 것이므로 그래도 되살린다: 로그인하고 보던 코스·초대 화면으로 돌아온다 (2026-12-09)
  Future<void> _restore(SavedScreens saved) async {
    User? user;
    try {
      user = await FirebaseAuth.instance.authStateChanges().first.timeout(const Duration(seconds: 6));
    } catch (_) {
      user = FirebaseAuth.instance.currentUser;
    }
    if (!mounted) return;
    final uid = user?.uid ?? '';
    final loggedInHere = user != null && !user.isAnonymous && GoogleWebLogin.cameBackFrom(saved.uid);
    if (uid != saved.uid && !loggedInHere) {
      _openHome();
      return;
    }
    final navigator = Navigator.of(context);
    navigator.pushReplacement(
      RestoredPageRoute(builder: (_) => HomeScreen(initialTab: saved.tab)),
    );
    await ScreenRestore.instance.restoring(() => ScreenRestorer.rebuild(navigator, saved.screens));
    _resumeKakaoLogin();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primary,
      body: Center(
        child: Text(
          'Co:urse',
          style: AppText.logo.copyWith(color: Colors.white),
        ),
      ),
    );
  }
}
