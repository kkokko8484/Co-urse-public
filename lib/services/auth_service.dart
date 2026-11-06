
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  // 현재 로그인한 사용자
  User? get currentUser => _auth.currentUser;

  // 로그인 상태 변경 감지
  Stream<User?> get authStateChanges => _auth.authStateChanges();

  // 회원가입
  Future<UserCredential> signUp({
    required String email,
    required String password,
    required String nickname,
  }) async {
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
        'email': user.email,
        'nickname': nickname.trim(),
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

    return credential;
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

  // 로그아웃
  Future<void> signOut() async {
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

  // 닉네임 변경
  Future<void> updateNickname(String nickname) async {
    final user = _requireUser;
    final trimmed = nickname.trim();

    await _firestore.collection('users').doc(user.uid).set(
      {'nickname': trimmed},
      SetOptions(merge: true),
    );
    await user.updateDisplayName(trimmed);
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
    await _firestore.collection('users').doc(user.uid).delete();

    await user.delete();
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
