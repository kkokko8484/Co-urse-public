import 'package:flutter/material.dart';

/// Co:urse 디자인 기준 (색). 화면에서는 여기 있는 색만 쓴다.
/// - 메인은 주황 하나. 버튼·선택·강조는 모두 주황.
/// - AI가 만든 내용(추천 이유, AI 배지)만 민트.
/// - 글자·배경·선은 회색 단계로만 구분한다. (토스처럼 남색 기운의 회색)
class AppColors {
  AppColors._();

  // ── 브랜드 ──
  static const Color primary = Color(0xFFFF7A29); // 메인 주황
  static const Color primaryDark = Color(0xFFE8650F); // 눌렀을 때
  static const Color primarySoft = Color(0xFFFFF3EB); // 선택된 칩·연한 강조 배경
  static const Color primaryBorder = Color(0xFFFF7A29);
  static const Color primarySoftBorder = Color(0xFFFFC9A6); // 선택된 칩 테두리 (primarySoft 바탕 위)
  static const Color primaryText = Color(0xFFB5530F); // 작은 주황 글자 (흰·primarySoft 바탕에서 4.5:1 넘김)
  static const Color primaryLine = Color(0xFFFFC8A3); // 코스 타임라인 점선

  // ── AI ──
  static const Color ai = Color(0xFF14A38B); // AI 추천 이유·배지 글자
  static const Color aiSoft = Color(0xFFE8F7F3); // AI 추천 이유 배경

  // ── 글자 ──
  static const Color textPrimary = Color(0xFF191F28); // 제목·본문
  static const Color textSecondary = Color(0xFF6B7684); // 설명
  static const Color textTertiary = Color(0xFFB0B8C1); // 힌트·비활성

  // ── 배경·선 ──
  static const Color background = Color(0xFFFFFFFF); // 화면 바탕
  static const Color surface = Color(0xFFF7F8FA); // 회색 채움 (입력창, 보조 버튼, 칩)
  static const Color surfaceSubtle = Color(0xFFF9FAFB); // 아주 연한 구역 배경
  static const Color divider = Color(0xFFE5E8EB); // 구분선·카드 테두리
  static const Color dividerSoft = Color(0xFFF2F4F6); // 카드 안의 얇은 구분선
  static const Color chipBorder = Color(0xFFE5E8EB);
  static const Color chipBackground = Color(0xFFF9FAFB);

  // ── 상태 ──
  static const Color danger = Color(0xFFF04452); // 삭제·오류
  static const Color dangerSoft = Color(0xFFFFEEEE);
  static const Color success = Color(0xFF14A38B); // 완료 표시 (버튼에는 쓰지 않는다)
  static const Color successSoft = Color(0xFFE8F7F3); // 완료 배지 배경 (응답 완료 등)
  static const Color star = Color(0xFFFFB800); // 별점

  // ── 카테고리 카드 (홈·테마) ──
  static const Color peachCardStart = Color(0xFFFFF3EB);
  static const Color peachCardEnd = Color(0xFFFFE8D9);
  static const Color mintCardStart = Color(0xFFE8F7F3);
  static const Color mintCardEnd = Color(0xFFD6F0E9);

  static const List<Color> tealAccent = [Color(0xFF2CC3A8), Color(0xFF14A38B)];

  // ── 탐색 'AI에게 물어보기' 카드 ──
  /// 주황빛이 도는 흰 바탕. 그 위에 왼쪽 위는 peachCardEnd, 오른쪽 아래는 mintCardEnd 빛을 번지게 한다.
  static const Color aiCardBase = Color(0xFFFFFAF6);
}

/// Co:urse 디자인 기준 (그림자). 흰 바탕 위 카드를 살짝 띄울 때만 쓴다.
class AppShadow {
  AppShadow._();

  /// 추천 코스 카드·AI 장소 카드: 넓고 옅은 그림자 + 테두리 역할의 짧은 그림자
  static const List<BoxShadow> card = [
    BoxShadow(color: Color(0x0F191F28), blurRadius: 16, offset: Offset(0, 4)),
    BoxShadow(color: Color(0x0A191F28), blurRadius: 3, offset: Offset(0, 1)),
  ];
}

/// Co:urse 디자인 기준 (모서리 둥글기). 둥근 모서리는 이 단계만 쓴다.
/// 알약·동그라미(높이의 절반)는 예외.
class AppRadius {
  AppRadius._();

  /// 작은 배지·태그 (AI 맞춤, 아이콘 상자 30 이하)
  static const double sm = 8;

  /// 선택 칩, 사진 썸네일, 작은 상자 (AI 추천 이유 칸)
  static const double md = 12;

  /// 버튼, 입력창, 일반 카드·정보 상자, 메뉴
  static const double lg = 16;

  /// 큰 카드(홈 타일, 사진 카드, 일정 카드), 바텀시트, 팝업
  static const double xl = 24;
}

/// Co:urse 디자인 기준 (글자). 크기는 이 단계만 쓴다: 24 / 20 / 18 / 16 / 15 / 14 / 13 / 12
/// 굵기는 굵게(700)·중간(600)·보통(400~500)만.
class AppText {
  AppText._();

  /// 앱 글꼴 (pubspec.yaml의 family 이름, assets/fonts)
  /// 버튼·앱바·팝업처럼 글자 모양을 통째로 정하는 곳은 테마 글꼴을 물려받지 못하니, 그런 TextStyle에는 이 이름을 꼭 넣는다.
  static const String fontFamily = 'Pretendard';

  /// 아래 탭 화면(탐색·일정·마이페이지) 맨 위 제목
  static const TextStyle tabTitle = TextStyle(fontFamily: fontFamily, fontSize: 28, fontWeight: FontWeight.w700, height: 1.3, color: AppColors.textPrimary, letterSpacing: -0.6);

  static const TextStyle title1 = TextStyle(fontFamily: fontFamily, fontSize: 24, fontWeight: FontWeight.w700, height: 1.35, color: AppColors.textPrimary, letterSpacing: -0.4);
  static const TextStyle title2 = TextStyle(fontFamily: fontFamily, fontSize: 20, fontWeight: FontWeight.w700, height: 1.4, color: AppColors.textPrimary, letterSpacing: -0.3);
  static const TextStyle title3 = TextStyle(fontFamily: fontFamily, fontSize: 18, fontWeight: FontWeight.w700, height: 1.4, color: AppColors.textPrimary, letterSpacing: -0.2);
  static const TextStyle headline = TextStyle(fontFamily: fontFamily, fontSize: 16, fontWeight: FontWeight.w600, height: 1.45, color: AppColors.textPrimary);
  static const TextStyle body = TextStyle(fontFamily: fontFamily, fontSize: 15, fontWeight: FontWeight.w400, height: 1.55, color: AppColors.textPrimary);
  static const TextStyle bodyStrong = TextStyle(fontFamily: fontFamily, fontSize: 15, fontWeight: FontWeight.w600, height: 1.5, color: AppColors.textPrimary);
  static const TextStyle label = TextStyle(fontFamily: fontFamily, fontSize: 14, fontWeight: FontWeight.w500, height: 1.45, color: AppColors.textSecondary);
  static const TextStyle caption = TextStyle(fontFamily: fontFamily, fontSize: 13, fontWeight: FontWeight.w400, height: 1.45, color: AppColors.textSecondary);
  static const TextStyle small = TextStyle(fontFamily: fontFamily, fontSize: 12, fontWeight: FontWeight.w400, height: 1.4, color: AppColors.textTertiary);

  /// 'Co:urse' 로고 글자 (스플래시·로그인/회원가입 화면). 위 크기 단계의 예외.
  /// 색은 쓰는 곳에서 정한다: 스플래시는 흰색, 로그인/회원가입은 주황.
  static const TextStyle logo = TextStyle(fontFamily: fontFamily, fontSize: 44, fontWeight: FontWeight.w700, letterSpacing: 0.5);
}
