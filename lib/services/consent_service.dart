import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// 개인정보 동의 (2026-12-08 보안 점검, 피드백 "가입 시 개인정보 활용 동의·주기적 고지").
/// users/{uid}.consent 에 둔다. 회원도 모임 게스트(익명 계정)도 같은 자리 (규칙: 본인만 읽고 쓴다).
/// - 필수: 개인정보 수집·이용 (이름·취향·모임·일정). 안 하면 회원 기능·모임 설문을 쓸 수 없다.
/// - 선택: 건강 정보(못 먹는 음식·알레르기). 개인정보보호법의 민감정보로 볼 수 있어 따로 받는다.
///   안 하면 그 질문을 숨기고, 저장된 값도 지운다.
/// - 주기 고지: 동의(또는 지난 고지)에서 [noticeInterval]이 지나면 한 번 알리고 다시 센다.
/// - 처리방침 문구가 바뀌면 [currentVersion]을 올린다 → 다시 동의를 받는다.
class ConsentService {
  ConsentService({FirebaseFirestore? firestore, FirebaseAuth? auth})
      : _firestoreOverride = firestore,
        _authOverride = auth;

  final FirebaseFirestore? _firestoreOverride;
  final FirebaseAuth? _authOverride;

  // 쓸 때 꺼낸다 (Firebase를 띄우지 않은 화면 테스트에서도 만들 수 있게)
  FirebaseFirestore get _firestore => _firestoreOverride ?? FirebaseFirestore.instance;
  FirebaseAuth get _auth => _authOverride ?? FirebaseAuth.instance;

  /// 로그인한 계정 uid (Firebase가 없거나 로그아웃이면 null)
  String? get _uid {
    try {
      return _auth.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  /// 동의를 물을 계정이 있는지. 없으면(로그아웃·Firebase 없음) 화면은 질문을 그대로 보인다
  /// (저장은 로그인해야 되고, 서버 규칙이 동의 없이 건강 정보를 받지 않는다)
  bool get hasAccount => _uid != null;

  /// 처리방침·동의 문구 판 (web/privacy.html, privacy_policy_screen.dart와 같이 올린다)
  static const int currentVersion = 1;

  /// 처리방침 시행일 (화면에 보인다)
  static const String effectiveDate = '2026년 12월 9일';

  /// 주기 고지 간격
  static const Duration noticeInterval = Duration(days: 365);

  /// 이번 실행에서 읽거나 저장한 동의 (uid → 상태). 화면마다 다시 읽지 않게.
  static final Map<String, ConsentStatus> _cache = {};

  /// 지금 계정의 동의 (캐시에 있으면 그대로)
  Future<ConsentStatus> load({bool fresh = false}) async {
    final user = _auth.currentUser;
    if (user == null) return ConsentStatus.none;
    if (!fresh && _cache[user.uid] != null) return _cache[user.uid]!;
    final snapshot = await _firestore.collection('users').doc(user.uid).get();
    final status = ConsentStatus.fromUserData(snapshot.data());
    _cache[user.uid] = status;
    return status;
  }

  /// 캐시에 있는 지금 계정의 동의 (아직 안 읽었으면 null)
  ConsentStatus? get cached {
    final uid = _uid;
    return uid == null ? null : _cache[uid];
  }

  /// 동의 저장. 건강 정보에 동의하지 않으면 저장된 건강 정보를 지운다.
  Future<ConsentStatus> save({required bool health}) async {
    final user = _auth.currentUser;
    if (user == null) throw Exception('로그인이 필요해요.');
    final now = DateTime.now();
    final ref = _firestore.collection('users').doc(user.uid);
    // 동의하지 않으면 저장된 건강 정보부터 지운다 (규칙: 건강 정보가 남아 있으면 동의 없이 회원 문서를 쓸 수 없다)
    if (!health) await _clearHealthData(ref);
    await ref.set({
      'consent': {
        'version': currentVersion,
        'agreedAt': Timestamp.fromDate(now),
        'noticedAt': Timestamp.fromDate(now),
        'health': health,
        'healthAt': health ? Timestamp.fromDate(now) : null,
      },
    }, SetOptions(merge: true));
    final status = ConsentStatus(version: currentVersion, agreedAt: now, noticedAt: now, health: health);
    _cache[user.uid] = status;
    return status;
  }

  /// 건강 정보 동의만 바꾼다 (마이페이지 '개인정보' 화면, 설문의 '동의하고 입력하기').
  /// 거두면 저장된 못 먹는 음식·알레르기를 지운다 (진행 중인 모임 응답은 [clearGroupHealthAnswers]로 따로).
  Future<ConsentStatus> setHealth(bool health) async {
    final user = _auth.currentUser;
    if (user == null) throw Exception('로그인이 필요해요.');
    final ref = _firestore.collection('users').doc(user.uid);
    final now = DateTime.now();
    // 거둘 때는 지우고 나서 적는다 (규칙: 동의 없이 건강 정보를 남겨 둘 수 없다)
    if (!health) {
      await _clearHealthData(ref);
      await clearGroupHealthAnswers();
    }
    await ref.set({
      'consent': {
        'health': health,
        'healthAt': health ? Timestamp.fromDate(now) : null,
      },
    }, SetOptions(merge: true));
    final before = _cache[user.uid] ?? await load(fresh: true);
    final status = before.copyWith(health: health);
    _cache[user.uid] = status;
    return status;
  }

  /// 주기 고지를 보여 줬다고 적는다
  Future<void> markNoticed() async {
    final user = _auth.currentUser;
    if (user == null) return;
    final now = DateTime.now();
    await _firestore.collection('users').doc(user.uid).set({
      'consent': {'noticedAt': Timestamp.fromDate(now)},
    }, SetOptions(merge: true));
    final before = _cache[user.uid];
    if (before != null) _cache[user.uid] = before.copyWith(noticedAt: now);
  }

  /// 내 취향에 저장된 건강 정보(못 먹는 음식·알레르기·그 밖에 못 먹는 음식)를 지운다
  static Future<void> _clearHealthData(DocumentReference<Map<String, dynamic>> ref) async {
    final snapshot = await ref.get();
    final prefs = snapshot.data()?['preferences'];
    if (prefs is! Map) return;
    await ref.update({
      'preferences.dietaryRestrictions': <String>[],
      'preferences.dietaryStrict': false,
      'preferences.dietaryNote': '',
    });
  }

  /// 내 모임 설문 응답의 건강 정보를 지운다 (건강 정보 동의를 거둘 때)
  Future<void> clearGroupHealthAnswers() async {
    final user = _auth.currentUser;
    if (user == null) return;
    try {
      final answers = await _firestore.collection('group_preferences').where('userId', isEqualTo: user.uid).get();
      for (final doc in answers.docs) {
        await doc.reference.update({
          'dietaryRestrictions': <String>[],
          'dietaryStrict': false,
          'dietaryNote': '',
        });
      }
    } catch (e) {
      debugPrint('모임 응답 건강 정보 지우기 실패: $e');
    }
  }

  /// 로그아웃·탈퇴 때 (다른 계정으로 바뀌면 다시 읽게)
  static void forget() => _cache.clear();
}

/// 저장된 동의
class ConsentStatus {
  /// 동의한 문구 판 (0이면 동의한 적 없음)
  final int version;
  final DateTime? agreedAt;

  /// 마지막으로 알린 때 (동의 때도 적는다)
  final DateTime? noticedAt;

  /// 건강 정보(못 먹는 음식·알레르기) 수집 동의
  final bool health;

  const ConsentStatus({required this.version, this.agreedAt, this.noticedAt, this.health = false});

  static const none = ConsentStatus(version: 0);

  factory ConsentStatus.fromUserData(Map<String, dynamic>? userData) {
    final raw = userData?['consent'];
    if (raw is! Map) return none;
    DateTime? time(Object? v) => v is Timestamp ? v.toDate() : null;
    return ConsentStatus(
      version: (raw['version'] as num?)?.toInt() ?? 0,
      agreedAt: time(raw['agreedAt']),
      noticedAt: time(raw['noticedAt']) ?? time(raw['agreedAt']),
      health: raw['health'] == true,
    );
  }

  /// 지금 문구로 필수 동의를 했는지
  bool get isCurrent => version >= ConsentService.currentVersion && agreedAt != null;

  /// 주기 고지를 할 때인지
  bool noticeDue(DateTime now) {
    final last = noticedAt ?? agreedAt;
    return isCurrent && last != null && now.difference(last) >= ConsentService.noticeInterval;
  }

  ConsentStatus copyWith({bool? health, DateTime? noticedAt}) => ConsentStatus(
        version: version,
        agreedAt: agreedAt,
        noticedAt: noticedAt ?? this.noticedAt,
        health: health ?? this.health,
      );
}
