import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

/// 웹 버전을 PC처럼 넓은 화면에서 열면, 캐치테이블처럼 가운데에 휴대폰 폭 기둥만 두고 양옆은 비운다.
/// (그대로 두면 [ResponsiveScale]이 화면 폭에 맞춰 앱을 가로로 쭉 늘린다)
/// 휴대폰(세로 화면)과 앱(안드로이드·iOS)에서는 아무것도 바꾸지 않는다.
class WebPhoneFrame extends StatelessWidget {
  /// 기둥 폭 = 화면 높이 × 이 값. 앱 기준 화면(411×820, 약 0.5)보다 조금 넓게.
  static const double maxAspect = 0.6;

  /// 기둥 바깥 바탕색
  static const Color outside = Color(0xFFF2F2F4);

  final Widget child;

  const WebPhoneFrame({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return child;
    final mq = MediaQuery.of(context);
    final size = mq.size;
    if (size.isEmpty) return child;

    final width = size.height * maxAspect;
    if (size.width <= width + 1) return child;

    return ColoredBox(
      color: outside,
      child: Center(
        child: Container(
          width: width,
          height: size.height,
          decoration: const BoxDecoration(
            color: Colors.white,
            boxShadow: [BoxShadow(color: Color(0x14000000), blurRadius: 24)],
          ),
          child: ClipRect(
            child: MediaQuery(
              data: mq.copyWith(size: Size(width, size.height)),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
