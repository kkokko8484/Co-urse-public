import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 어떤 안드로이드 폰·태블릿에서도 화면 비율이 같게 보이도록 앱 전체를 통째로 키우거나 줄인다.
///
/// - 화면은 항상 폭 [designWidth](개발·확인에 쓴 에뮬레이터 폭) 기준으로 그린 뒤, 실제 화면에 맞춰 늘린다.
///   그래서 좁은 폰에서 글자가 잘리거나, 넓은 폰에서 여백만 늘어나는 일이 없다.
/// - 태블릿처럼 폭에 비해 키가 짧은 화면은 너무 커져서 아래가 잘리지 않게 높이 [minDesignHeight]도 같이 본다.
/// - 휴대폰 글자 크기 설정은 따르지 않는다. (글자만 커지면 비율이 깨진다)
class ResponsiveScale extends StatelessWidget {
  static const double designWidth = 411;
  static const double minDesignHeight = 820;

  final Widget child;

  const ResponsiveScale({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    if (size.isEmpty) return child;

    final scale = math.min(size.width / designWidth, size.height / minDesignHeight);
    final logical = size / scale;

    return MediaQuery(
      data: mq.copyWith(
        size: logical,
        // 사진은 실제 화면 해상도에 맞춰 받는다.
        devicePixelRatio: mq.devicePixelRatio * scale,
        padding: mq.padding / scale,
        viewPadding: mq.viewPadding / scale,
        viewInsets: mq.viewInsets / scale, // 키보드 높이
        systemGestureInsets: mq.systemGestureInsets / scale,
        textScaler: TextScaler.noScaling,
      ),
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.fill,
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: logical.width,
            height: logical.height,
            child: child,
          ),
        ),
      ),
    );
  }
}
