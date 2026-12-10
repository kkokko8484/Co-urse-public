import 'dart:convert';
import 'dart:io';

import 'package:course_app/firebase_options.dart';
import 'package:course_app/services/auth_service.dart';
import 'package:course_app/services/google_web_login.dart';
import 'package:course_app/services/invite_link_service.dart';
import 'package:course_app/services/kakao_web_login.dart';
import 'package:course_app/services/screen_restore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 웹 모임 초대·로그인 (2026-12-09, 아이폰 사파리·카카오톡 안 브라우저):
/// - 카카오톡 안 브라우저의 [브라우저로 열기]가 초대 코드 없이 홈만 열던 문제 (InviteLinkService.reopenLink)
/// - 구글 로그인 창에 간 사이 탭이 다시 열리면 아무 말 없이 로그인이 풀려 있던 문제 (GoogleWebLogin)
///   → 폰 브라우저는 이 탭에서 구글 로그인 화면에 다녀오고(리디렉션), 돌아오면 보던 화면을 로그인한 계정으로 되살린다
/// - 팝업을 못 여는 브라우저에서는 이 탭에서 카카오 로그인으로 간다 (kakao_callback.html과 표시 이름이 같아야 한다)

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

/// 모임 참여 화면(GroupJoinScreen)처럼 'join'으로 적히는 화면 (진짜 화면은 Firebase가 있어야 만들 수 있다)
class _JoinLike extends StatefulWidget {
  const _JoinLike(this.code);

  final String code;

  @override
  State<_JoinLike> createState() => _JoinLikeState();
}

class _JoinLikeState extends State<_JoinLike> with RestorableScreen<_JoinLike> {
  @override
  String? get restoreKind => 'join';

  @override
  Map<String, dynamic>? restoreData() => {'code': widget.code};

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('모임 참여'));
}

void main() {
  group('구글 로그인 중 표시', () {
    late _MemoryStorage storage;
    late DateTime now;

    setUp(() {
      storage = _MemoryStorage();
      now = DateTime(2026, 12, 9, 15);
      GoogleWebLogin.storage = storage;
      GoogleWebLogin.clock = () => now;
    });

    tearDown(() {
      GoogleWebLogin.storage = const BrowserStorage();
      GoogleWebLogin.clock = DateTime.now;
    });

    test('이 탭에만 적고, 다시 열렸을 때 10분 안이면 한 번만 꺼낸다', () {
      GoogleWebLogin.markPending();
      expect(storage.session[GoogleWebLogin.pendingKey], isNotNull);
      expect(storage.local, isEmpty, reason: '새 탭으로 사이트를 다시 연 사람에게는 알리지 않는다');

      now = now.add(const Duration(minutes: 3));
      final pending = GoogleWebLogin.take();
      expect(pending, isNotNull);
      expect(pending!.redirect, isFalse, reason: '컴퓨터 팝업');
      expect(storage.session, isEmpty);
      expect(GoogleWebLogin.take(), isNull);
    });

    test('로그인 창이 끝나 지운 표시, 10분이 지난 표시, 읽을 수 없는 표시는 꺼내지 않는다', () {
      GoogleWebLogin.markPending();
      GoogleWebLogin.clearPending();
      expect(GoogleWebLogin.take(), isNull);

      GoogleWebLogin.markPending();
      now = now.add(const Duration(minutes: 11));
      expect(GoogleWebLogin.take(), isNull);
      expect(storage.session, isEmpty);

      storage.session[GoogleWebLogin.pendingKey] = 'not json';
      expect(GoogleWebLogin.take(), isNull);
      storage.session[GoogleWebLogin.pendingKey] = jsonEncode({'at': 'x'});
      expect(GoogleWebLogin.take(), isNull);
      expect(storage.session, isEmpty);
    });

    test('이 탭에서 구글에 다녀왔으면, 로그인을 누른 계정으로 적은 화면만 로그인한 계정으로 되살린다', () {
      // 로그인 전(빈 글자)에 보던 화면
      GoogleWebLogin.markPending(redirect: true, fromUid: '');
      now = now.add(const Duration(minutes: 2));
      expect(GoogleWebLogin.cameBackFrom(''), isTrue);
      expect(GoogleWebLogin.cameBackFrom('other-uid'), isFalse, reason: '다른 계정으로 적은 화면은 되살리지 않는다');
      expect(GoogleWebLogin.cameBackFrom(''), isTrue, reason: '되살리기는 표시를 지우지 않는다 (이어 받기가 꺼낸다)');

      final pending = GoogleWebLogin.take();
      expect(pending!.redirect, isTrue);
      expect(pending.fromUid, '');
      expect(GoogleWebLogin.cameBackFrom(''), isFalse, reason: '이어 받기가 꺼낸 뒤에는 끝');

      // 모임 게스트 계정에서
      GoogleWebLogin.markPending(redirect: true, fromUid: 'guest-1');
      expect(GoogleWebLogin.cameBackFrom('guest-1'), isTrue);
      expect(GoogleWebLogin.cameBackFrom(''), isFalse);

      // 컴퓨터 팝업이면 이 탭은 구글에 가지 않았다 (계정이 바뀌었으면 되살리지 않는다)
      GoogleWebLogin.markPending(fromUid: '');
      expect(GoogleWebLogin.cameBackFrom(''), isFalse);

      // 10분이 지난 표시
      GoogleWebLogin.markPending(redirect: true, fromUid: '');
      now = now.add(const Duration(minutes: 11));
      expect(GoogleWebLogin.cameBackFrom(''), isFalse);
    });

    test('폰·태블릿 브라우저만 이 탭에서 구글에 다녀오고, 컴퓨터는 팝업', () {
      expect(GoogleWebLogin.redirectOn(TargetPlatform.iOS), isTrue);
      expect(GoogleWebLogin.redirectOn(TargetPlatform.android), isTrue);
      for (final desktop in [TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux]) {
        expect(GoogleWebLogin.redirectOn(desktop), isFalse, reason: '$desktop');
      }
      expect(GoogleWebLogin.useRedirect, isFalse, reason: '앱(웹이 아닌 곳)은 구글 로그인 SDK');
    });
  });

  test('웹 Firebase 로그인 주소가 앱 주소(web.app)와 같다 (다르면 사파리에서 구글에 다녀온 결과를 못 받는다)', () {
    expect(DefaultFirebaseOptions.web.authDomain, 'course-80961.web.app');
  });

  test('구글 로그인 실패 안내: 창을 닫았거나 취소했으면 아무 말 하지 않는다', () {
    for (final code in ['popup-closed-by-user', 'cancelled-popup-request', 'user-cancelled']) {
      expect(AuthService.googleErrorMessage(code), isNull, reason: code);
    }
    expect(AuthService.googleErrorMessage('network-request-failed'), '네트워크 연결을 확인해 주세요.');
    expect(AuthService.googleErrorMessage('account-exists-with-different-credential'), contains('다른 로그인 방식'));
    expect(AuthService.googleErrorMessage('something-new'), 'Google 로그인에 실패했습니다. 다시 시도해 주세요.');
  });

  group('카카오톡 안 브라우저의 [브라우저로 열기] 주소', () {
    setUp(() {
      ScreenRestore.instance
        ..resetForTest()
        ..enabled = true
        ..storage = _MemoryStorage()
        ..currentUid = (() => '')
        ..clock = (() => DateTime(2026, 12, 9, 15));
    });

    tearDown(() {
      ScreenRestore.instance
        ..resetForTest()
        ..enabled = false;
    });

    testWidgets('모임 참여 화면이 열려 있으면 그 초대 코드로 연다 (주소창에서는 코드를 지운 뒤라)', (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(navigatorKey: navigator, home: const Scaffold(body: Text('홈'))));
      expect(InviteLinkService.instance.reopenLink(), isNull, reason: '링크 없이 연 앱은 지금 주소 그대로');

      navigator.currentState!.push(MaterialPageRoute(builder: (_) => const _JoinLike('abc123')));
      await tester.pumpAndSettle();
      // 웹이 아니라서 origin은 빈 글자
      expect(InviteLinkService.instance.reopenLink(), '/?invite=ABC123');

      navigator.currentState!.pop();
      navigator.currentState!.push(MaterialPageRoute(builder: (_) => const _JoinLike('AB')));
      await tester.pumpAndSettle();
      expect(InviteLinkService.instance.reopenLink(), isNull, reason: '다 치지 않은 코드는 쓰지 않는다');

      // 시험이 끝나며 화면을 치울 때 다시 적으려는 타이머가 남지 않게
      ScreenRestore.instance
        ..saveNow()
        ..enabled = false;
    });
  });

  test('이 탭에서 로그인 창으로 갔다는 표시 이름이 돌아오는 페이지와 같다', () {
    final html = File('web/kakao_callback.html').readAsStringSync();
    expect(html, contains("sessionStorage.getItem('${KakaoWebLogin.sameTabKey}')"));
    expect(html, contains("sessionStorage.removeItem('${KakaoWebLogin.sameTabKey}')"));
    expect(html, contains("localStorage.setItem('${KakaoWebLogin.resultKey}'"));
  });
}
