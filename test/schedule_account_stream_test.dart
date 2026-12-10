import 'dart:async';

import 'package:course_app/services/auth_stream.dart';
import 'package:flutter_test/flutter_test.dart';

/// 로그인 상태 스트림 (2026-11-24 버그 점검 H9)
/// 게스트 → 회원 연결(uid 그대로)에는 다시 구독하고, 토큰 갱신처럼 같은 계정이면 다시 구독하지 않는다.
typedef _Account = ({String? uid, bool guest});

void main() {
  test('로그아웃 상태의 계정 값', () {
    expect(accountKeyOf(null), (null, false));
  });

  test('같은 계정이면 다시 구독하지 않고, 게스트가 회원이 되면 다시 구독한다', () async {
    final changes = StreamController<_Account>();
    final built = <_Account>[];
    final results = <String>[];
    final sub = switchMap(
      distinctBy(changes.stream, (_Account a) => (a.uid, a.guest)),
      (_Account a) {
        built.add(a);
        return Stream.value('${a.uid}/${a.guest ? '게스트' : '회원'}');
      },
    ).listen(results.add);

    changes
      ..add((uid: 'u1', guest: true)) // 초대 코드로 게스트 참여
      ..add((uid: 'u1', guest: true)) // 토큰 갱신
      ..add((uid: 'u1', guest: false)) // 회원가입 (같은 uid로 연결)
      ..add((uid: 'u1', guest: false)) // 프로필 변경
      ..add((uid: null, guest: false)); // 로그아웃
    await pumpEventQueue();

    expect(built, hasLength(3));
    expect(results, ['u1/게스트', 'u1/회원', 'null/회원']);
    await sub.cancel();
    await changes.close();
  });

  test('계정이 바뀌면 이전 계정의 실시간 조회를 끊는다', () async {
    final changes = StreamController<String>();
    final cancelled = <String>[];
    final sub = switchMap(changes.stream, (String uid) {
      final query = StreamController<String>(onCancel: () => cancelled.add(uid));
      query.add(uid);
      return query.stream;
    }).listen((_) {});

    changes
      ..add('a')
      ..add('b');
    await pumpEventQueue();
    expect(cancelled, ['a']);

    await sub.cancel();
    expect(cancelled, ['a', 'b']);
    await changes.close();
  });
}
