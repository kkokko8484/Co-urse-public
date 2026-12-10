
import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:kakao_flutter_sdk_user/kakao_flutter_sdk_user.dart' as kakao;

import '../config/api_keys.dart';
import '../web/web_bridge.dart';
import 'auth_stream.dart';
import 'group_service.dart';
import 'kakao_web_login.dart';
import 'member_profile.dart';
import 'push_service.dart';

class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  // 현재 로그인한 사용자
  User? get currentUser => _auth.currentUser;

  // 로그인 상태 변경 감지
  // 2026-11-24 버그 점검 H9: 게스트 → 회원 연결도 알리도록 userChanges() 기반, 같은 계정이면 거른다.
  Stream<User?> get authStateChanges => accountChanges(_auth);

  /// 마지막 [signUp]에서 가입 확인 메일을 보냈는지
  bool lastVerificationSent = false;

  // 회원가입 (이메일). [name]은 실명이다. 취향은 이어지는 가입 마무리(sign_up_flow.dart)에서 받는다.
  Future<UserCredential> signUp({
    required String email,
    required String password,
    required String name,
  }) async {
    final realName = normalizeRealName(name);
    // 모임에 게스트(익명)로 참여 중이었다면 같은 uid로 이메일 계정을 연결해
    // 참여 중인 모임 기록이 그대로 이어지게 한다.
    final current = _auth.currentUser;
    final credential = current != null && current.isAnonymous
        ? await current.linkWithCredential(
            EmailAuthProvider.credential(
              email: email.trim(),
              password: password,
            ),
          )
        : await _auth.createUserWithEmailAndPassword(
            email: email.trim(),
            password: password,
          );

    final user = credential.user;

    if (user == null) {
      throw Exception('회원가입한 사용자 정보를 가져오지 못했습니다.');
    }

    try {
      await _firestore.collection('users').doc(user.uid).set({
        'uid': user.uid,
        // 2026-12-08 보안 점검: 이메일은 Firebase 인증에만 둔다 (회원 문서에 따로 저장하지 않는다)
        'name': realName,
        // 예전 이름 칸도 실명으로 (member_profile.dart)
        'nickname': realName,
        'profileImage': null,
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      // 사용자 정보 저장에 실패하면 새로 만든 인증 계정은 정리한다.
      // (게스트 계정을 연결한 경우는 모임 기록이 있으므로 지우지 않는다)
      if (current == null || !current.isAnonymous) {
        await user.delete();
      }
      rethrow;
    }

    // 이메일 주인 확인 메일 (2026-12-10 "진짜 회원가입처럼"). 보내지 못해도 가입은 그대로 끝낸다
    lastVerificationSent = false;
    try {
      await _auth.setLanguageCode('ko');
    } catch (e) {
      debugPrint('메일 언어 바꾸기 실패: $e');
    }
    try {
      await user.sendEmailVerification();
      lastVerificationSent = true;
    } catch (e) {
      debugPrint('가입 확인 메일 보내기 실패: $e');
    }

    return credential;
  }

  /// 비밀번호 재설정 메일 (2026-12-10). 가입하지 않은 이메일이어도 Firebase는 알려 주지 않는다(계정 있는지 숨김)
  Future<void> sendPasswordReset(String email) async {
    try {
      await _auth.setLanguageCode('ko');
    } catch (e) {
      debugPrint('메일 언어 바꾸기 실패: $e');
    }
    await _auth.sendPasswordResetEmail(email: email.trim());
  }

  // 로그인
  Future<UserCredential> signIn({
    required String email,
    required String password,
  }) async {
    return await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  /// 웹(폰 브라우저): 이 탭에서 구글 로그인 화면에 다녀온 뒤 로그인을 마저 끝낸다 (2026-12-09, google_web_login.dart).
  /// 로그인 자체는 Firebase가 페이지를 열 때 끝내 두므로 결과만 받아 회원 문서를 만든다. 모임 게스트 계정에 연결하려다
  /// 그 구글 계정이 이미 회원이면 그 계정으로 로그인한다 (팝업과 같다).
  /// 처음 가입이면 true, 기존 회원이면 false, 받을 결과가 없으면 null (구글에 다녀오지 않았거나 마치지 않고 돌아왔다).
  Future<bool?> finishGoogleRedirect() async {
    if (!kIsWeb) return null;
    UserCredential result;
    try {
      result = await _auth.getRedirectResult();
    } on FirebaseAuthException catch (e) {
      final existing = e.credential;
      if (e.code != 'credential-already-in-use' || existing == null) rethrow;
      result = await _auth.signInWithCredential(existing);
    }
    final user = result.user;
    if (user == null) return null;
    return saveGoogleMember(user);
  }

  /// 구글로 처음 로그인했으면 회원 문서를 만든다 (이미 있으면 덮지 않는다). 처음이면 true.
  /// 구글 이름은 이름으로 쓰지 않는다: 실명은 이어지는 가입 마무리(sign_up_flow.dart)에서 직접 적는다.
  Future<bool> saveGoogleMember(User user) async {
    final userRef = _firestore.collection('users').doc(user.uid);
    final userDoc = await userRef.get();
    if (!userDoc.exists) {
      await userRef.set({
        'uid': user.uid,
        'profileImage': user.photoURL,
        'createdAt': FieldValue.serverTimestamp(),
      });
    }
    return !userDoc.exists;
  }

  /// 구글 로그인 실패 안내 (로그인 화면과, 구글에 다녀온 뒤 이어 받기가 같이 쓴다).
  /// 창을 닫았거나 구글 화면에서 취소했으면 null: 아무 말 하지 않는다.
  static String? googleErrorMessage(String code) => switch (code) {
        'popup-closed-by-user' || 'cancelled-popup-request' || 'user-cancelled' => null,
        'popup-blocked' => '팝업이 막혔어요. 브라우저에서 팝업을 허용해 주세요.',
        'unauthorized-domain' => '이 주소에서는 Google 로그인을 쓸 수 없어요. (Firebase 승인 도메인 확인)',
        'account-exists-with-different-credential' => '이 이메일은 다른 로그인 방식으로 가입되어 있습니다.',
        'network-request-failed' => '네트워크 연결을 확인해 주세요.',
        'operation-not-allowed' => 'Firebase 콘솔에서 Google 로그인을 활성화해 주세요.',
        _ => 'Google 로그인에 실패했습니다. 다시 시도해 주세요.',
      };

  /// 카카오 로그인 (docs/specs/kakao_login.md)
  /// 카카오 인증 → 서버 함수 kakaoLogin이 카카오 토큰을 확인하고 Firebase 로그인 토큰을 준다 → Firebase 로그인.
  /// 모임에 게스트로 참여 중이었으면 서버가 같은 계정을 회원으로 바꿔서 모임 기록이 이어진다.
  /// 처음 가입이면 true, 기존 회원이면 false, 사용자가 카카오 로그인을 취소하면 null.
  /// [onWindowDone]: 웹에서 로그인 창이 인가 코드를 돌려준 뒤(서버 확인 전) 부른다 (로그인 화면이 버튼을 다시 막는 때).
  Future<bool?> signInWithKakao({void Function()? onWindowDone}) async {
    if (kIsWeb) {
      // 웹: 카카오 SDK가 웹 로그인을 지원하지 않아서 카카오 로그인 창을 직접 열고,
      // 받은 인가 코드를 서버(kakaoLoginWeb)가 카카오 토큰으로 바꿔 확인한다.
      final code = await _loginToKakaoWeb();
      if (code == null) return null;
      onWindowDone?.call();
      return _finishKakaoWeb(code);
    }
    final kakaoToken = await _loginToKakao();
    if (kakaoToken == null) return null;
    final result = await FirebaseFunctions.instanceFor(region: 'asia-northeast3')
        .httpsCallable('kakaoLogin')
        .call({'accessToken': kakaoToken.accessToken});
    return _signInWithKakaoResult(result);
  }

  /// 웹: 카카오 로그인 창에 간 사이 사파리가 이 탭을 다시 열었으면, 로그인 창이 돌려준 결과로 로그인을 마저 끝낸다
  /// ([KakaoWebLogin], 2026-12-09). 이어 받을 로그인이 없거나 취소였으면 null, 처음 가입이면 true, 기존 회원이면 false.
  Future<bool?> resumeKakaoWebLogin() async {
    if (!kIsWeb) return null;
    final pending = KakaoWebLogin.pending();
    if (pending == null) return null;
    // 게스트였다면 그 계정을 회원으로 바꿀 수 있게, 다시 열린 뒤 로그인 상태가 돌아온 다음에 본다
    User? user;
    try {
      user = await _auth.authStateChanges().first.timeout(const Duration(seconds: 6));
    } catch (_) {
      user = _auth.currentUser;
    }
    // 그사이 다른 방법으로 회원 로그인을 했으면 이어 받지 않는다
    if (user != null && !user.isAnonymous) {
      KakaoWebLogin.clearPendingIf(pending.state);
      return null;
    }
    final result = await KakaoWebLogin.waitForResult(pending.state);
    KakaoWebLogin.clearPendingIf(pending.state);
    // 기다리는 사이 구글·이메일 등으로 로그인했으면 그 계정을 카카오 계정으로 바꾸지 않는다
    final now = _auth.currentUser;
    if (now != null && !now.isAnonymous) return null;
    final code = _codeFrom(result, pending.state);
    if (code == null) return null;
    return _finishKakaoWeb(code);
  }

  /// 웹: 받은 인가 코드를 서버(kakaoLoginWeb)가 카카오 토큰으로 바꿔 확인하고 Firebase 로그인 토큰을 준다.
  Future<bool> _finishKakaoWeb(String code) async {
    final result = await FirebaseFunctions.instanceFor(region: 'asia-northeast3')
        .httpsCallable('kakaoLoginWeb')
        .call({'code': code, 'redirectUri': _kakaoWebRedirectUri});
    return _signInWithKakaoResult(result);
  }

  /// 서버가 준 Firebase 로그인 토큰으로 로그인하고, 처음이면 회원 정보를 만든다. 처음 가입이면 true.
  Future<bool> _signInWithKakaoResult(HttpsCallableResult<dynamic> result) async {
    final data = Map<String, dynamic>.from(result.data as Map);

    final credential = await _auth.signInWithCustomToken(data['token'] as String);
    final user = credential.user;
    if (user == null) {
      throw Exception('로그인 사용자 정보를 가져오지 못했습니다.');
    }

    // 처음 가입일 때만 회원 정보를 만든다. (이미 있으면 덮지 않는다)
    // 카카오 닉네임은 이름으로 쓰지 않는다: 실명은 이어지는 가입 마무리(sign_up_flow.dart)에서 직접 적는다.
    final userRef = _firestore.collection('users').doc(user.uid);
    final userDoc = await userRef.get();
    if (!userDoc.exists) {
      await userRef.set({
        'uid': user.uid,
        'profileImage': data['profileImage'],
        'provider': 'kakao',
        'createdAt': FieldValue.serverTimestamp(),
      });
    }
    return !userDoc.exists;
  }

  /// 웹 카카오 로그인 창이 돌아오는 주소. 카카오 디벨로퍼스 > 카카오 로그인 > Redirect URI에 등록해야 한다.
  static String get _kakaoWebRedirectUri => '$browserOrigin/kakao_callback.html';

  /// 웹: 카카오 로그인 창(팝업, 아이폰은 새 탭)을 열어 인가 코드를 받는다. 취소하면 null.
  /// 첫 await 전에 창을 열어야 브라우저가 막지 않는다.
  Future<String?> _loginToKakaoWeb() async {
    if (ApiKeys.kakaoRestApiKey.isEmpty) {
      throw Exception('KAKAO_REST_API_KEY가 없어 카카오 로그인을 할 수 없어요.');
    }
    final random = Random.secure();
    final state = List.generate(16, (_) => random.nextInt(16).toRadixString(16)).join();
    final url = Uri.https('kauth.kakao.com', '/oauth/authorize', {
      'client_id': ApiKeys.kakaoRestApiKey,
      'redirect_uri': _kakaoWebRedirectUri,
      'response_type': 'code',
      'state': state,
    }).toString();

    // 로그인 창에 간 사이 사파리가 이 탭을 다시 열어도 결과를 이어 받게 적어 둔다 ([resumeKakaoWebLogin]).
    // (기다리지 않고 바로 적으므로 창은 여전히 버튼을 누른 그 순간에 열린다)
    KakaoWebLogin.markPending(state);
    final Map<String, String>? result;
    try {
      // 팝업을 못 여는 브라우저(카카오톡 안 브라우저 등)에서는 이 탭에서 로그인 창으로 간다.
      // 그러면 이 기다림은 끝나지 않고(페이지가 떠남), 돌아온 앱이 위의 '로그인 중' 표시로 마저 끝낸다 (2026-12-09)
      result = await openLoginPopup(url, resultKey: KakaoWebLogin.resultKey, sameTabKey: KakaoWebLogin.sameTabKey);
    } finally {
      KakaoWebLogin.clearPendingIf(state);
    }
    return _codeFrom(result, state);
  }

  /// 로그인 창이 돌려준 값에서 인가 코드를 꺼낸다. 창을 닫았거나 취소했으면 null
  static String? _codeFrom(Map<String, String>? result, String state) {
    if (result == null) return null;
    final error = result['error'];
    if (error == 'access_denied') return null;
    if (error != null) throw Exception('카카오 로그인 오류: $error ${result['error_description'] ?? ''}');
    if (result['state'] != state) throw Exception('카카오 로그인 확인 값이 맞지 않아요.');
    return result['code'];
  }

  /// 카카오톡이 있으면 카카오톡으로, 없거나 안 되면 카카오 계정(웹)으로 인증한다. 취소하면 null.
  Future<kakao.OAuthToken?> _loginToKakao() async {
    if (await kakao.isKakaoTalkInstalled()) {
      try {
        return await kakao.UserApi.instance.loginWithKakaoTalk();
      } catch (e) {
        // 카카오톡 화면에서 취소를 눌렀으면 멈춘다. 그 밖의 실패(카카오톡에 로그인 안 됨 등)는 계정 로그인으로.
        if (e is PlatformException && e.code == 'CANCELED') return null;
        debugPrint('카카오톡 로그인 실패, 카카오 계정으로 다시 시도: $e');
      }
    }
    try {
      return await kakao.UserApi.instance.loginWithKakaoAccount();
    } on kakao.KakaoAuthException catch (e) {
      if (e.error == kakao.AuthErrorCause.accessDenied) return null;
      rethrow;
    }
  }

  // 로그아웃
  Future<void> signOut() async {
    // 로그아웃하면 지울 권한이 없어지므로 먼저: 이 폰으로 이 계정의 푸시가 오지 않게
    // (2026-11-24 버그 점검 L11: 오프라인이면 3초만 기다리고 넘어간다)
    await PushService.instance.forgetThisDevice();
    // 카카오로 로그인했었다면 카카오 쪽 토큰도 지운다. (다음에 다른 카카오 계정으로 로그인할 수 있게)
    try {
      // 2026-11-24 버그 점검 L11: 오프라인이면 응답이 늦을 수 있어 짧게만 기다린다.
      await kakao.UserApi.instance.logout().timeout(const Duration(seconds: 3));
    } catch (_) {
      // 카카오로 로그인한 적 없으면 지울 토큰이 없어 실패한다. 상관없다.
    }
    await _auth.signOut();
  }

  /// 이메일/비밀번호로 가입한 계정인지 (비밀번호 변경은 이 경우에만 가능)
  bool get usesPassword =>
      _auth.currentUser?.providerData
          .any((info) => info.providerId == 'password') ??
      false;

  User get _requireUser {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('로그인이 필요한 기능입니다.');
    }
    return user;
  }

  /// 실명 저장 (가입 마무리, 개인정보 수정). 예전 이름 칸(nickname)도 같은 값으로 바꾼다.
  Future<void> updateName(String name) async {
    final user = _requireUser;
    final realName = normalizeRealName(name);
    final problem = validateRealName(realName);
    if (problem != null) throw Exception(problem);

    await _firestore.collection('users').doc(user.uid).set(
      {'name': realName, 'nickname': realName},
      SetOptions(merge: true),
    );
    // 화면은 users 문서의 이름을 쓰므로 계정 표시 이름은 기다리지 않는다 (못 바꿔도 괜찮다).
    unawaited(
      user.updateDisplayName(realName).catchError((Object e) {
        debugPrint('계정 표시 이름 변경 실패: $e');
      }),
    );
  }

  // 비밀번호 변경 (현재 비밀번호로 본인 확인 후 변경)
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final user = _requireUser;
    await _reauthenticateWithPassword(user, currentPassword);
    await user.updatePassword(newPassword);
  }

  /// 회원 탈퇴: 본인 확인 → 내 데이터(일정, 코스, 장소, 회원 정보) 삭제 → 계정 삭제.
  /// 이메일 가입자는 [password]로 본인 확인을 한다.
  /// 소셜 로그인 계정은 최근에 로그인한 경우에만 탈퇴할 수 있다. (Firebase 보안 정책)
  Future<void> deleteAccount({String? password}) async {
    final user = _requireUser;

    if (usesPassword) {
      await _reauthenticateWithPassword(user, password ?? '');
    } else {
      final lastSignIn = user.metadata.lastSignInTime;
      final recent = lastSignIn != null &&
          DateTime.now().difference(lastSignIn) < const Duration(minutes: 5);
      if (!recent) {
        throw FirebaseAuthException(code: 'requires-recent-login');
      }
    }

    // 2026-11-24 버그 점검 L14: 진행 중인 모임은 참여 기록을 지우기 전에 '나가기'로 정리한다.
    await _leaveActiveGroups();

    // 계정을 지우면 Firestore 접근 권한도 사라지므로 데이터를 먼저 지운다.
    // 모임에서 확정된 코스는 방장 이름으로 저장되지만 다른 참여자들의 일정이 함께 쓰므로 남겨 둔다.
    final groupCourseIds = await _groupCourseIds(user.uid);

    await _deleteWhereUserId('schedules', user.uid);
    await _deleteWhereUserId(
      'course_places',
      user.uid,
      keep: (data) => groupCourseIds.contains(data['courseId']),
    );
    await _deleteWhereUserId(
      'courses',
      user.uid,
      keep: (data) => data['groupSessionId'] != null,
    );
    // 모임 참여 기록·모임용 취향도 지운다. (다른 참여자 대기실에서 빠진다)
    await _deleteWhereUserId('group_members', user.uid);
    await _deleteWhereUserId('group_preferences', user.uid);
    // 푸시 토큰: 실패해도 탈퇴는 계속한다 (보안 규칙을 아직 안 올린 경우 등. 서버가 안 쓰는 토큰은 알아서 지운다)
    try {
      await _deleteWhereUserId(PushService.collection, user.uid);
    } catch (e) {
      debugPrint('푸시 토큰 삭제 실패: $e');
    }
    await _firestore.collection('users').doc(user.uid).delete();

    await user.delete();

    // 카카오로 가입한 계정이면 카카오 쪽 앱 연결도 끊는다. (다시 로그인하면 동의 화면부터 새로)
    try {
      await kakao.UserApi.instance.unlink();
    } catch (_) {
      // 카카오 로그인 토큰이 없는 계정(이메일·구글)은 실패한다. 상관없다.
    }
  }

  /// 진행 중인 모임(모임 목록의 '참여 중인 모임'과 같은 기준)에서 '나가기'를 한다.
  /// 방장 넘기기·예상 인원 줄이기·내 수정 요청 취소까지 해서 남은 사람들이 나를 기다리지 않게 한다.
  /// 실패해도 탈퇴는 계속한다. (남은 참여 기록은 아래에서 지운다)
  Future<void> _leaveActiveGroups() async {
    final groups = GroupService();
    try {
      final sessions = await groups.watchMySessions().first;
      for (final session in sessions) {
        try {
          await groups.leaveSession(session.id);
        } catch (e) {
          debugPrint('탈퇴: 모임 나가기 실패 (${session.id}) $e');
        }
      }
    } catch (e) {
      debugPrint('탈퇴: 참여 중인 모임 불러오기 실패 $e');
    }
  }

  /// 내가 방장으로 확정한 모임 코스 id들
  Future<Set<String>> _groupCourseIds(String uid) async {
    final snapshot = await _firestore
        .collection('courses')
        .where('userId', isEqualTo: uid)
        .get();
    return {
      for (final doc in snapshot.docs)
        if (doc.data()['groupSessionId'] != null) doc.id,
    };
  }

  Future<void> _reauthenticateWithPassword(User user, String password) async {
    final email = user.email;
    if (email == null) {
      throw Exception('이메일 정보를 찾을 수 없습니다.');
    }

    await user.reauthenticateWithCredential(
      EmailAuthProvider.credential(email: email, password: password),
    );
  }

  /// [keep]이 true인 문서는 남긴다.
  Future<void> _deleteWhereUserId(
    String collection,
    String uid, {
    bool Function(Map<String, dynamic> data)? keep,
  }) async {
    final snapshot = await _firestore
        .collection(collection)
        .where('userId', isEqualTo: uid)
        .get();

    final docs = snapshot.docs
        .where((doc) => keep == null || !keep(doc.data()))
        .toList();

    // 배치 한 번에 최대 500건
    for (var i = 0; i < docs.length; i += 500) {
      final batch = _firestore.batch();
      for (final doc in docs.skip(i).take(500)) {
        batch.delete(doc.reference);
      }
      await batch.commit();
    }
  }
}
