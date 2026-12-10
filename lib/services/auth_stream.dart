import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';

/// 로그인 상태 스트림: (uid, 게스트 여부)가 실제로 바뀔 때만 보낸다.
/// 2026-11-24 버그 점검 H9: authStateChanges()는 게스트 → 회원 연결(uid 그대로) 때 울리지 않는다.
/// userChanges()는 연결도 알려 주지만 토큰 갱신마다 울려서, 같은 계정이면 거른다 (Firestore 재구독 방지).
Stream<User?> accountChanges([FirebaseAuth? auth]) =>
    distinctBy((auth ?? FirebaseAuth.instance).userChanges(), accountKeyOf);

/// 계정 구분 값: (uid, 게스트 여부). 로그아웃이면 (null, false)
(String?, bool) accountKeyOf(User? user) => (user?.uid, user?.isAnonymous ?? false);

/// [source]에서 [keyOf] 값이 바로 앞과 같은 이벤트는 거른다.
Stream<T> distinctBy<T, K>(Stream<T> source, K Function(T value) keyOf) =>
    source.distinct((previous, next) => keyOf(previous) == keyOf(next));

/// 로그인 상태가 바뀔 때마다 이전 계정의 구독을 끊고 새 계정으로 다시 구독한다.
///
/// `authStateChanges().asyncExpand(...)`는 안쪽 스트림(Firestore 실시간 조회)이 끝나야
/// 다음 로그인 변화를 처리하는데, 실시간 조회는 끝나지 않으므로 로그아웃·계정 변경이 반영되지 않는다.
/// 그래서 이 함수로 바꿔 쓴다. (게스트 → 회원 연결도 [accountChanges]로 잡는다)
Stream<T> switchOnAuthChanges<T>(Stream<T> Function(User? user) build) {
  StreamSubscription<User?>? authSubscription;
  StreamSubscription<T>? innerSubscription;
  late final StreamController<T> controller;

  controller = StreamController<T>(
    onListen: () {
      authSubscription = accountChanges().listen(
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

/// 여러 스트림의 값을 하나로 합친다 (어느 것에서 와도 보낸다). 하나가 끝나도 남은 것이 있으면 계속 받고, 모두 끝나면 끝난다.
/// 일정 목록이 장소 변경·서버의 일정 정리·다시 읽기 신호를 함께 받을 때 쓴다 (FirestoreService.watchSchedules, 2026-12-09)
Stream<T> mergeStreams<T>(Iterable<Stream<T>> sources) {
  final subscriptions = <StreamSubscription<T>>[];
  late final StreamController<T> controller;

  controller = StreamController<T>(
    onListen: () {
      final list = sources.toList();
      var open = list.length;
      if (open == 0) {
        controller.close();
        return;
      }
      for (final source in list) {
        subscriptions.add(source.listen(
          controller.add,
          onError: controller.addError,
          onDone: () {
            if (--open == 0) controller.close();
          },
        ));
      }
    },
    onCancel: () async {
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
    },
  );

  return controller.stream;
}

/// [source]가 새 값을 낼 때마다 이전 안쪽 구독을 끊고 [build]로 만든 새 스트림을 구독한다.
/// (asyncExpand는 끝나지 않는 실시간 조회를 기다리느라 다음 값을 처리하지 못한다)
Stream<R> switchMap<T, R>(Stream<T> source, Stream<R> Function(T value) build) {
  StreamSubscription<T>? outer;
  StreamSubscription<R>? inner;
  late final StreamController<R> controller;

  controller = StreamController<R>(
    onListen: () {
      outer = source.listen(
        (value) {
          inner?.cancel();
          inner = build(value).listen(controller.add, onError: controller.addError);
        },
        onError: controller.addError,
      );
    },
    onCancel: () async {
      await inner?.cancel();
      await outer?.cancel();
    },
  );

  return controller.stream;
}
