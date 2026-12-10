import 'dart:convert';

import 'package:course_app/screens/kakao_login_resume.dart';
import 'package:course_app/services/kakao_web_login.dart';
import 'package:course_app/services/screen_restore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 웹 카카오 로그인 이어 받기 (2026-12-09, services/kakao_web_login.dart):
/// 아이폰 사파리가 카카오 로그인 창에 간 사이 앱 탭을 다시 열면 로그인이 풀린 채로 돌아오던 문제.

class _MemoryStorage extends RestoreStorage {
  final Map<String, String> session = {};
  final Map<String, String> local = {};

  @override
  String? read(String key, {required bool session}) => (session ? this.session : local)[key];

  @override
  void write(String key, String? value, {required bool session}) {
    final map = session ? this.session : local;
    if (value == null) {
      map.remove(key);
    } else {
      map[key] = value;
    }
  }
}

void main() {
  late _MemoryStorage storage;
  late DateTime now;

  setUp(() {
    storage = _MemoryStorage();
    now = DateTime(2026, 12, 9, 13);
    KakaoWebLogin.storage = storage;
    KakaoWebLogin.clock = () => now;
  });

  tearDown(() {
    KakaoWebLogin.storage = const BrowserStorage();
    KakaoWebLogin.clock = DateTime.now;
  });

  /// 카카오 로그인 창(web/kakao_callback.html)이 적는 모양 그대로
  void callbackWrites(Map<String, String> values) {
    storage.local[KakaoWebLogin.resultKey] = jsonEncode({'type': 'kakao-login', ...values});
  }

  test('로그인 창을 열기 전 표시는 이 탭과 브라우저 양쪽에 남고, 탭 저장소가 비어도 읽힌다', () {
    KakaoWebLogin.markPending('abc123');
    expect(storage.session[KakaoWebLogin.pendingKey], isNotNull);
    expect(storage.local[KakaoWebLogin.pendingKey], isNotNull);

    // 사파리가 탭을 새로 열어 이 탭 저장소가 사라진 경우
    storage.session.clear();
    final pending = KakaoWebLogin.pending();
    expect(pending?.state, 'abc123');
    expect(pending?.at, now);
  });

  test('10분이 지난 표시와 읽을 수 없는 표시는 버린다', () {
    KakaoWebLogin.markPending('old');
    now = now.add(const Duration(minutes: 11));
    expect(KakaoWebLogin.pending(), isNull);
    expect(storage.session, isEmpty);
    expect(storage.local, isEmpty);

    storage.local[KakaoWebLogin.pendingKey] = '{"state": 3}';
    expect(KakaoWebLogin.pending(), isNull);
    expect(storage.local, isEmpty);

    storage.local[KakaoWebLogin.pendingKey] = 'not json';
    expect(KakaoWebLogin.pending(), isNull);
  });

  test('표시는 확인 값이 같을 때만 지운다 (그사이 새로 누른 로그인의 표시는 남긴다)', () {
    KakaoWebLogin.markPending('new');
    KakaoWebLogin.clearPendingIf('old');
    expect(KakaoWebLogin.pending()?.state, 'new');
    KakaoWebLogin.clearPendingIf('new');
    expect(KakaoWebLogin.pending(), isNull);
  });

  test('결과는 확인 값이 같을 때만 꺼내고, 꺼내면 지운다', () {
    callbackWrites({'code': 'kakao-code', 'state': 'other'});
    expect(KakaoWebLogin.takeResult('abc123'), isNull);
    expect(storage.local[KakaoWebLogin.resultKey], isNotNull, reason: '다른 로그인의 결과는 건드리지 않는다');

    callbackWrites({'code': 'kakao-code', 'state': 'abc123'});
    final result = KakaoWebLogin.takeResult('abc123');
    expect(result?['code'], 'kakao-code');
    expect(storage.local[KakaoWebLogin.resultKey], isNull);
    expect(KakaoWebLogin.takeResult('abc123'), isNull);
  });

  test('이미 와 있는 결과는 바로 받는다 (로그인을 마친 뒤 탭이 다시 열린 경우)', () async {
    KakaoWebLogin.markPending('abc123');
    callbackWrites({'code': 'kakao-code', 'state': 'abc123'});
    final result = await KakaoWebLogin.waitForResult('abc123').timeout(const Duration(seconds: 1));
    expect(result?['code'], 'kakao-code');
  });

  test('결과가 늦게 와도 기다렸다가 받는다 (로그인 창에 있는 사이 탭이 다시 열린 경우)', () async {
    KakaoWebLogin.markPending('abc123');
    final waiting = KakaoWebLogin.waitForResult('abc123');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    callbackWrites({'error': 'access_denied', 'state': 'abc123'});
    final result = await waiting.timeout(const Duration(seconds: 3));
    expect(result?['error'], 'access_denied');
  });

  test('로그인을 새로 누르거나 10분이 지나면 기다리기를 그만둔다', () async {
    KakaoWebLogin.markPending('first');
    final replaced = KakaoWebLogin.waitForResult('first');
    KakaoWebLogin.markPending('second');
    expect(await replaced.timeout(const Duration(seconds: 3)), isNull);
    expect(KakaoWebLogin.pending()?.state, 'second', reason: '새로 누른 로그인의 표시는 그대로');

    final expired = KakaoWebLogin.waitForResult('second');
    now = now.add(const Duration(minutes: 11));
    expect(await expired.timeout(const Duration(seconds: 3)), isNull);
  });

  testWidgets('앱(웹이 아닌 곳)에서는 이어 받기를 하지 않는다', (tester) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: key, home: const SizedBox()));
    KakaoWebLogin.markPending('abc123');
    callbackWrites({'code': 'kakao-code', 'state': 'abc123'});
    expect(KakaoLoginResume.enabled, isFalse);
    await KakaoLoginResume.start(key);
    expect(storage.local[KakaoWebLogin.resultKey], isNotNull, reason: '결과를 건드리지 않는다');
  });
}
