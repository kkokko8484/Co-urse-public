import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';

/// 로그인 상태가 바뀔 때마다 이전 계정의 구독을 끊고 새 계정으로 다시 구독한다.
///
/// `authStateChanges().asyncExpand(...)`는 안쪽 스트림(Firestore 실시간 조회)이 끝나야
/// 다음 로그인 변화를 처리하는데, 실시간 조회는 끝나지 않으므로 로그아웃·계정 변경이 반영되지 않는다.
/// 그래서 이 함수로 바꿔 쓴다.
Stream<T> switchOnAuthChanges<T>(Stream<T> Function(User? user) build) {
  StreamSubscription<User?>? authSubscription;
  StreamSubscription<T>? innerSubscription;
  late final StreamController<T> controller;

  controller = StreamController<T>(
    onListen: () {
      authSubscription = FirebaseAuth.instance.authStateChanges().listen(
        (user) {
          innerSubscription?.cancel();
          innerSubscription = build(user).listen(
            controller.add,
            onError: controller.addError,
          );
        },
        onError: controller.addError,
      );
    },
    onCancel: () async {
      await innerSubscription?.cancel();
      await authSubscription?.cancel();
    },
  );

  return controller.stream;
}
