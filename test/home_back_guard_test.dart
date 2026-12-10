import 'package:course_app/widgets/home_back_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-07 피드백: 안드로이드 뒤로 버튼에 앱이 통째로 꺼졌다 (lib/widgets/home_back_guard.dart).
/// 홈 탭에서는 한 번 누르면 안내만, 2초 안에 한 번 더 눌러야 꺼진다. 다른 탭은 홈 탭으로, 위에 열린 화면은 닫힌다.
/// 웹은 닫을 앱이 없어서 홈 탭에서 눌러도 그대로 머문다 (2026-12-08 친구 코드와 합침).
void main() {
  /// 앱을 닫으라는 요청 (SystemNavigator.pop)
  late List<String> exits;

  /// 뒤로를 앱이 처리한다고 시스템에 알린 값 (안드로이드 16 '예측 뒤로'에서 쓰는 값)
  late List<bool> frameworkHandlesBack;

  /// 홈 화면처럼: 아래 탭 번호를 [tab]이 들고, [열기]로 홈 위에 화면 하나를 연다.
  Future<ValueNotifier<int>> pumpHome(WidgetTester tester, {bool canExit = true}) async {
    exits = [];
    frameworkHandlesBack = [];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') exits.add(call.method);
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
        frameworkHandlesBack.add(call.arguments as bool);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    // 앱이 화면에 떠 있는 상태 (아니면 뒤로 처리 여부를 시스템에 알리지 않는다)
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    final tab = ValueNotifier<int>(0);
    addTearDown(tab.dispose);
    await tester.pumpWidget(MaterialApp(
      home: ValueListenableBuilder<int>(
        valueListenable: tab,
        builder: (context, index, _) => HomeBackGuard(
          atHome: index == 0,
          onGoHome: () => tab.value = 0,
          canExit: canExit,
          child: Scaffold(
            body: Builder(
              builder: (context) => Column(children: [
                Text('탭 $index'),
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('다른 화면'))),
                  ),
                  child: const Text('열기'),
                ),
              ]),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return tab;
  }

  /// 폰 뒤로 버튼. 앱이 처리했으면 true, 앱을 닫으면 false.
  Future<bool> pressBack(WidgetTester tester) async {
    final handled = await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return handled;
  }

  testWidgets('홈 탭: 한 번 누르면 꺼지지 않고 안내만, 2초 안에 한 번 더 누르면 꺼진다', (tester) async {
    await pumpHome(tester);

    expect(await pressBack(tester), isTrue);
    expect(find.text(HomeBackGuard.message), findsOneWidget);
    expect(exits, isEmpty);

    await tester.pump(const Duration(milliseconds: 800));
    expect(await pressBack(tester), isFalse);
    expect(exits, hasLength(1));
  });

  testWidgets('홈 탭: 2초가 지나면 처음부터 (다시 한 번 눌러도 안 꺼진다)', (tester) async {
    await pumpHome(tester);

    await pressBack(tester);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text(HomeBackGuard.message), findsNothing);

    expect(await pressBack(tester), isTrue);
    expect(find.text(HomeBackGuard.message), findsOneWidget);
    expect(exits, isEmpty);
  });

  testWidgets('다른 탭: 홈 탭으로 간다 (안내도 없고 꺼지지도 않는다)', (tester) async {
    final tab = await pumpHome(tester);
    tab.value = 2;
    await tester.pumpAndSettle();

    expect(await pressBack(tester), isTrue);
    expect(tab.value, 0);
    expect(find.text('탭 0'), findsOneWidget);
    expect(find.text(HomeBackGuard.message), findsNothing);
    expect(exits, isEmpty);
  });

  testWidgets('홈 위에 열린 화면: 뒤로로 그 화면만 닫히고, 다음 뒤로는 안내만', (tester) async {
    await pumpHome(tester);
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    expect(find.text('다른 화면'), findsOneWidget);

    expect(await pressBack(tester), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('다른 화면'), findsNothing);
    expect(find.text('탭 0'), findsOneWidget);
    expect(find.text(HomeBackGuard.message), findsNothing);

    expect(await pressBack(tester), isTrue);
    expect(find.text(HomeBackGuard.message), findsOneWidget);
    expect(exits, isEmpty);
  });

  testWidgets('안내 뒤 2초 안에 다른 화면을 열었다 닫아도 처음부터 (바로 꺼지지 않는다)', (tester) async {
    await pumpHome(tester);
    await pressBack(tester);

    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    await pressBack(tester); // 열린 화면 닫기
    await tester.pumpAndSettle();

    expect(await pressBack(tester), isTrue);
    expect(exits, isEmpty);
  });

  testWidgets('웹(닫을 앱이 없음): 홈 탭에서 몇 번을 눌러도 안내 없이 그대로 머문다', (tester) async {
    final tab = await pumpHome(tester, canExit: false);

    expect(await pressBack(tester), isTrue);
    expect(find.text(HomeBackGuard.message), findsNothing);
    await tester.pump(const Duration(milliseconds: 800));
    expect(await pressBack(tester), isTrue);
    expect(exits, isEmpty);
    expect(find.text('탭 0'), findsOneWidget);

    // 다른 탭에서는 웹도 홈 탭으로 간다
    tab.value = 2;
    await tester.pumpAndSettle();
    expect(await pressBack(tester), isTrue);
    expect(tab.value, 0);
  });

  testWidgets('안드로이드 16 예측 뒤로: 홈 탭에선 앱이 먼저 받고, 안내 뒤 2초 동안만 시스템에 넘긴다', (tester) async {
    await pumpHome(tester);
    expect(frameworkHandlesBack, isNotEmpty);
    expect(frameworkHandlesBack.last, isTrue);

    await pressBack(tester);
    expect(frameworkHandlesBack.last, isFalse);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(frameworkHandlesBack.last, isTrue);
  });
}
