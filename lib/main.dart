import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:kakao_flutter_sdk_common/kakao_flutter_sdk_common.dart';

import 'app_colors.dart';
import 'screens/splash_screen.dart';
import 'services/push_service.dart';
import 'services/screen_restore.dart';
import 'services/shared_http.dart';
import 'widgets/responsive_scale.dart';
import 'widgets/web_phone_frame.dart';
import 'firebase_options.dart';
import 'web/web_bridge.dart';

// 앱 전체를 공유 HTTP 연결 안에서 실행한다 (요청마다 새 연결을 열지 않게, 2026-11-25 코스 만들기 속도).
// Flutter 초기화부터 runApp까지 모두 이 안에 있어야 한다 (초기화와 runApp의 Zone이 같아야 한다).
Future<void> main() => SharedHttp.run(() async {
      WidgetsFlutterBinding.ensureInitialized();

      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );

      await KakaoSdk.init(
        nativeAppKey: const String.fromEnvironment('KAKAO_NATIVE_APP_KEY'),
        // 웹의 카카오톡 공유(초대 카드·코스 카드)는 JavaScript 키로 보낸다 (2026-12-10)
        javaScriptAppKey: const String.fromEnvironment('KAKAO_JS_APP_KEY'),
      );

      // 웹: 브라우저 뒤로 가기가 사이트 밖으로 나가지 않게 앱 안 화면만 닫는다 (2026-12-07)
      if (kIsWeb) WidgetsBinding.instance.addObserver(_WebBackObserver());
      // 웹: 사파리가 예전 탭을 그대로 꺼내 보여 줘도 새로 배포한 버전으로 다시 불러온다 (2026-12-10)
      if (kIsWeb) reloadWhenNewVersion(beforeReload: ScreenRestore.instance.saveNow);

      runApp(const CourseApp());
    });

/// 웹에서 브라우저 뒤로 가기(휴대폰 뒤로 가기 포함)를 앱 안 뒤로 가기로 바꾼다.
/// 열린 화면·창이 있으면 닫고, 홈 다른 탭이면 홈 탭으로 간다 (home_screen.dart PopScope).
/// 홈 첫 화면처럼 더 닫을 게 없으면 그대로 머문다. 예전엔 여기서 사이트 밖으로 나가 버렸다.
class _WebBackObserver with WidgetsBindingObserver {
  @override
  Future<bool> didPopRoute() async {
    await PushService.navigatorKey.currentState?.maybePop();
    return true;
  }
}

/// 앱 전체 기본 모양 (토스·애플처럼 차분하게: 흰 바탕, 회색 채움, 주황 하나, 그림자 없음)
/// 화면마다 따로 정하지 않은 앱바·버튼·입력창·시트·스낵바가 모두 이 모양을 따른다.
ThemeData _theme() {
  final base = ThemeData(
    useMaterial3: true,
    // 앱 글꼴: Pretendard (assets/fonts, 400·500·600·700)
    // 아래 앱바·버튼·팝업·스낵바 글자처럼 TextStyle을 새로 정하면 이 설정을 덮어써서 시스템 글꼴이 된다.
    // 그래서 그런 곳에는 fontFamily: AppText.fontFamily를 꼭 같이 넣는다.
    fontFamily: AppText.fontFamily,
    colorScheme: ColorScheme.fromSeed(
      seedColor: AppColors.primary,
      primary: AppColors.primary,
      surface: AppColors.background,
      error: AppColors.danger,
    ),
  );
  final radius = BorderRadius.circular(AppRadius.lg);

  return base.copyWith(
    scaffoldBackgroundColor: AppColors.background,
    // 안드로이드에서도 아이폰처럼 옆으로 밀리며 넘어가는 화면 전환
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: CupertinoPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    }),
    // 누를 때 물결 대신 살짝 어두워지는 정도만
    splashFactory: NoSplash.splashFactory,
    highlightColor: const Color(0x0A000000),
    textTheme: base.textTheme.apply(
      bodyColor: AppColors.textPrimary,
      displayColor: AppColors.textPrimary,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.background,
      foregroundColor: AppColors.textPrimary,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(fontFamily: AppText.fontFamily, fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
      iconTheme: IconThemeData(color: AppColors.textPrimary, size: 24),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.divider, thickness: 1, space: 1),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        disabledBackgroundColor: AppColors.surface,
        disabledForegroundColor: AppColors.textTertiary,
        elevation: 0,
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        disabledBackgroundColor: AppColors.surface,
        disabledForegroundColor: AppColors.textTertiary,
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    // 보조 버튼은 흰 바탕 + 얇은 회색 테두리 (화면에서 테두리 색을 정하면 그 색)
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.textPrimary,
        side: const BorderSide(color: AppColors.divider),
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.textSecondary,
        textStyle: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 14, fontWeight: FontWeight.w500),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surface,
      hintStyle: const TextStyle(fontSize: 15, color: AppColors.textSecondary),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.background,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: AppColors.divider,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.background,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.xl)),
      titleTextStyle: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
      contentTextStyle: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 15, height: 1.5, color: AppColors.textSecondary),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFF333D4B),
      contentTextStyle: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 14, color: Colors.white, height: 1.4),
      actionTextColor: AppColors.primary,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 0,
    ),
    cardTheme: const CardThemeData(
      color: AppColors.background,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColors.primary),
    bottomNavigationBarTheme: const BottomNavigationBarThemeData(
      backgroundColor: AppColors.background,
      selectedItemColor: AppColors.textPrimary,
      unselectedItemColor: AppColors.textTertiary,
      elevation: 0,
    ),
  );
}

class CourseApp extends StatelessWidget {
  const CourseApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Co:urse',
      debugShowCheckedModeBanner: false,
      // 푸시를 누르면 모임 대기실을 연다 (services/push_service.dart)
      navigatorKey: PushService.navigatorKey,
      theme: _theme(),
      // 폰·태블릿 크기와 상관없이 같은 비율로 보이게 (lib/widgets/responsive_scale.dart)
      // 웹을 넓은 화면(PC)에서 열면 가운데 휴대폰 폭 기둥에만 그린다 (widgets/web_phone_frame.dart)
      builder: (context, child) => WebPhoneFrame(child: ResponsiveScale(child: child!)),
      home: const SplashScreen(),
    );
  }
}
