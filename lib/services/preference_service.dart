import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

/// 로그인 사용자의 '내 취향'을 users/{uid}.preferences 에 저장/조회한다.
class PreferenceService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  /// 회원 로그인 여부. 모임 참여용 익명(게스트) 계정은 회원이 아니다.
  bool get isLoggedIn {
    final user = _auth.currentUser;
    return user != null && !user.isAnonymous;
  }

  DocumentReference<Map<String, dynamic>>? get _userRef {
    final user = _auth.currentUser;
    if (user == null || user.isAnonymous) return null;
    return _firestore.collection('users').doc(user.uid);
  }

  /// 저장된 취향. 로그인 안 했거나 저장한 적이 없으면 null.
  Future<UserPreferences?> load() async {
    final ref = _userRef;
    if (ref == null) return null;

    final snapshot = await ref.get();
    return _fromUserData(snapshot.data());
  }

  Stream<UserPreferences?> watch() {
    final ref = _userRef;
    if (ref == null) return Stream.value(null);

    return ref.snapshots().map((snapshot) => _fromUserData(snapshot.data()));
  }

  Future<void> save(UserPreferences preferences) async {
    final ref = _userRef;
    if (ref == null) {
      throw Exception('로그인이 필요한 기능입니다.');
    }

    // 소셜 로그인 등으로 users 문서가 없을 수도 있어서 merge로 저장
    await ref.set({
      'preferences': {
        ...preferences.toMap(),
        'updatedAt': FieldValue.serverTimestamp(),
      },
    }, SetOptions(merge: true));
  }

  /// 코스 흐름에서 '방금 고른 취향을 저장할까요?'를 물어볼지.
  /// 로그인했고, 저장된 취향이 없고, 이 기기에서 이 계정에 물어본 적이 없을 때만 true.
  Future<bool> shouldOfferSaveOnce() async {
    final user = _auth.currentUser;
    if (user == null || user.isAnonymous) return false;

    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('$_saveOfferedKey${user.uid}') ?? false) return false;

    return await load() == null;
  }

  Future<void> markSaveOffered() async {
    final user = _auth.currentUser;
    if (user == null) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('$_saveOfferedKey${user.uid}', true);
  }

  static const _saveOfferedKey = 'preference_save_offered_';

  /// 로그인 직후 '취향 등록' 안내를 띄울지.
  /// 저장된 취향이 없고, 이 기기에서 이 계정이 '나중에 할게요'를 누른 적이 없을 때만 true.
  Future<bool> shouldShowWelcome() async {
    final user = _auth.currentUser;
    if (user == null || user.isAnonymous) return false;

    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('$_welcomeDismissedKey${user.uid}') ?? false) {
      return false;
    }

    return await load() == null;
  }

  Future<void> markWelcomeDismissed() async {
    final user = _auth.currentUser;
    if (user == null) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('$_welcomeDismissedKey${user.uid}', true);
  }

  static const _welcomeDismissedKey = 'preference_welcome_dismissed_';

  UserPreferences? _fromUserData(Map<String, dynamic>? data) {
    final raw = data?['preferences'];
    if (raw is! Map<String, dynamic>) return null;
    return UserPreferences.fromMap(raw);
  }
}
