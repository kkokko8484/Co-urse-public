import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

/// 홈 화면의 안드로이드 뒤로 버튼 (2026-12-07 피드백: "뒤로를 누르면 앱이 통째로 꺼진다", "심각한 오류")
///
/// 코스 등록·모임 만들기처럼 흐름이 끝나면 쌓인 화면을 닫고 홈으로 돌아온다(schedule_save.dart, group_create_screen.dart).
/// 거기서 '앞 화면으로 가겠지' 하고 뒤로를 한 번 더 누르면 앱이 바로 꺼졌다.
///
/// - 홈 탭이 아니면([atHome]이 false) [onGoHome]으로 홈 탭에 간다. (2026-11-24 버그 점검 M31)
/// - 홈 탭에서 처음 누르면 앱을 닫지 않고 [message]만 띄운다.
/// - [window] 안에 한 번 더 누르면 그때 앱을 닫는다.
/// - 웹([canExit]이 false)은 닫을 앱이 없어서 홈 탭에서 눌러도 안내 없이 그대로 머문다. (2026-12-08 친구 코드와 합침)
///
/// 두 번째 누름은 앱을 직접 닫지 않고 [PopScope.canPop]을 잠깐 열어 둔다.
/// 그래야 안드로이드 16의 '예측 뒤로'(뒤로를 시스템이 처리하는 방식)를 켜도 같은 순서로 움직인다.
class HomeBackGuard extends StatefulWidget {
  const HomeBackGuard({
    super.key,
    required this.atHome,
    required this.onGoHome,
    required this.child,
    this.window = const Duration(seconds: 2),
    this.canExit = !kIsWeb,
  });

  /// 지금 홈 탭인지
  final bool atHome;

  /// 다른 탭에서 뒤로를 누르면 부른다 (홈 탭으로 가기)
  final VoidCallback onGoHome;

  final Widget child;

  /// 첫 누름 뒤 이 시간 안에 한 번 더 누르면 앱을 닫는다
  final Duration window;

  /// 앱을 닫을 수 있는지 (웹은 닫을 앱이 없다)
  final bool canExit;

  static const String message = '뒤로 버튼을 한 번 더 누르면 앱이 꺼져요';

  @override
  State<HomeBackGuard> createState() => _HomeBackGuardState();
}

class _HomeBackGuardState extends State<HomeBackGuard> {
  /// 켜져 있는 동안 한 번 더 누르면 앱을 닫는다
  Timer? _armed;

  bool get _exitReady => widget.canExit && widget.atHome && (_armed?.isActive ?? false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 홈 위에 다른 화면이 열리면 처음부터 다시 센다 (돌아와서 뒤로를 누르면 다시 안내)
    if (ModalRoute.isCurrentOf(context) == false) _disarm();
  }

  @override
  void didUpdateWidget(HomeBackGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.atHome) _disarm();
  }

  @override
  void dispose() {
    _armed?.cancel();
    super.dispose();
  }

  void _disarm() {
    _armed?.cancel();
    _armed = null;
  }

  void _onBack() {
    if (!widget.atHome) {
      widget.onGoHome();
      return;
    }
    if (!widget.canExit) return;

    setState(() {
      _armed?.cancel();
      _armed = Timer(widget.window, () {
        if (mounted) setState(() => _armed = null);
      });
    });
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text(HomeBackGuard.message),
        duration: widget.window,
      ));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _exitReady,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: widget.child,
    );
  }
}
