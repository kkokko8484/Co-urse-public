import 'package:flutter/material.dart';

/// 소셜 로그인 버튼에 쓰는 공식 로고 (구글 'G', 카카오 말풍선)
///
/// 두 회사가 배포하는 공식 로고 모양(SVG 좌표)을 그대로 옮겨 그린다.
/// 이미지 파일 없이도 어떤 크기에서든 선명하다.
/// 브랜드 가이드상 모양·비율·색은 바꾸면 안 된다.
/// - 구글: developers.google.com/identity/branding-guidelines (48×48 기준, 4색)
/// - 카카오: developers.kakao.com/docs/latest/ko/kakaologin/design-guide (18×18 기준, 심볼 #000000)

/// 구글 'G' 로고
class GoogleLogo extends StatelessWidget {
  const GoogleLogo({super.key, this.size = 20});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: const CustomPaint(painter: _GoogleLogoPainter()),
    );
  }
}

/// 카카오 말풍선 심볼 (노란 #FEE500 바탕 위에 쓴다)
class KakaoLogo extends StatelessWidget {
  const KakaoLogo({super.key, this.size = 20});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: const CustomPaint(painter: _KakaoLogoPainter()),
    );
  }
}

class _GoogleLogoPainter extends CustomPainter {
  const _GoogleLogoPainter();

  static final Path _red = Path()
    ..moveTo(24, 9.5)
    ..relativeCubicTo(3.54, 0, 6.71, 1.22, 9.21, 3.6)
    ..relativeLineTo(6.85, -6.85)
    ..cubicTo(35.9, 2.38, 30.47, 0, 24, 0)
    ..cubicTo(14.62, 0, 6.51, 5.38, 2.56, 13.22)
    ..relativeLineTo(7.98, 6.19)
    ..cubicTo(12.43, 13.72, 17.74, 9.5, 24, 9.5)
    ..close();

  static final Path _blue = Path()
    ..moveTo(46.98, 24.55)
    ..relativeCubicTo(0, -1.57, -0.15, -3.09, -0.38, -4.55)
    ..lineTo(24, 20)
    ..relativeLineTo(0, 9.02)
    ..relativeLineTo(12.94, 0)
    ..relativeCubicTo(-0.58, 2.96, -2.26, 5.48, -4.78, 7.18)
    ..relativeLineTo(7.73, 6)
    ..relativeCubicTo(4.51, -4.18, 7.09, -10.36, 7.09, -17.65)
    ..close();

  static final Path _yellow = Path()
    ..moveTo(10.53, 28.59)
    ..relativeCubicTo(-0.48, -1.45, -0.76, -2.99, -0.76, -4.59)
    ..relativeCubicTo(0, -1.6, 0.27, -3.14, 0.76, -4.59)
    ..relativeLineTo(-7.98, -6.19)
    ..cubicTo(0.92, 16.46, 0, 20.12, 0, 24)
    ..relativeCubicTo(0, 3.88, 0.92, 7.54, 2.56, 10.78)
    ..relativeLineTo(7.97, -6.19)
    ..close();

  static final Path _green = Path()
    ..moveTo(24, 48)
    ..relativeCubicTo(6.48, 0, 11.93, -2.13, 15.89, -5.81)
    ..relativeLineTo(-7.73, -6)
    ..relativeCubicTo(-2.15, 1.45, -4.92, 2.3, -8.16, 2.3)
    ..relativeCubicTo(-6.26, 0, -11.57, -4.22, -13.47, -9.91)
    ..relativeLineTo(-7.98, 6.19)
    ..cubicTo(6.51, 42.62, 14.62, 48, 24, 48)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 48, size.height / 48);
    final paint = Paint();
    canvas.drawPath(_red, paint..color = const Color(0xFFEA4335));
    canvas.drawPath(_blue, paint..color = const Color(0xFF4285F4));
    canvas.drawPath(_yellow, paint..color = const Color(0xFFFBBC05));
    canvas.drawPath(_green, paint..color = const Color(0xFF34A853));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _KakaoLogoPainter extends CustomPainter {
  const _KakaoLogoPainter();

  static final Path _bubble = Path()
    ..moveTo(9, 0.6)
    ..cubicTo(4.0292, 0.6, 0, 3.7129, 0, 7.5523)
    ..cubicTo(0, 9.94, 1.5584, 12.0449, 3.9315, 13.2969)
    ..lineTo(2.933, 16.9445)
    ..cubicTo(2.8448, 17.2668, 3.2134, 17.5237, 3.4965, 17.3369)
    ..lineTo(7.8733, 14.4482)
    ..cubicTo(8.2427, 14.4838, 8.618, 14.5046, 9, 14.5046)
    ..cubicTo(13.9705, 14.5046, 18, 11.3918, 18, 7.5523)
    ..cubicTo(18, 3.7129, 13.9705, 0.6, 9, 0.6)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 18, size.height / 18);
    canvas.drawPath(_bubble, Paint()..color = const Color(0xFF000000));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
