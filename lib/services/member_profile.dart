import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/models.dart';
import 'consent_service.dart';

/// 회원 정보 (users/{uid}) 중 가입에 꼭 필요한 것: 실명과 내 취향. (docs/specs/member_signup.md)
/// - name: 실명. 이메일 가입은 가입 화면에서, 구글·카카오는 로그인한 뒤 '가입 마무리'에서 받는다.
///   모임에서 친구들이 누가 누군지 알아보는 이름이다.
/// - nickname: 예전 이름 칸. 실명을 저장할 때 같은 값으로 바꿔서, 아직 nickname을 읽는 곳도 실명을 보게 한다.
/// - preferences: 내 취향 (preference_service.dart). 예전 설문으로 고른 취향은 새 설문으로 한 번 다시 골라야 한다 (2026-12-03).
/// 둘 다 있어야 가입이 끝난 회원이다. 코스 만들기·모임은 가입이 끝난 회원만 쓸 수 있다 (login_required.dart).

/// 실명으로 받을 수 있는 가장 긴 길이 (빈칸 포함)
const int realNameMaxLength = 20;

/// 저장할 모양: 앞뒤 빈칸을 지우고, 가운데 빈칸은 하나로.
String normalizeRealName(String value) => value.trim().replaceAll(RegExp(r'\s+'), ' ');

/// 실명 확인: 한글(완성된 글자)이나 영문 2~20자. 문제가 있으면 안내 문구, 괜찮으면 null.
/// 숫자·기호·이모지, 자음·모음만 쓴 것(ㅋㅋ)은 받지 않는다.
String? validateRealName(String? value) {
  final name = normalizeRealName(value ?? '');
  if (name.isEmpty) return '이름을 입력해 주세요.';
  if (!RegExp(r'^[가-힣a-zA-Z ]+$').hasMatch(name)) {
    return '실명을 한글이나 영문으로 적어 주세요.';
  }
  if (name.replaceAll(' ', '').length < 2) return '이름을 두 글자 이상 적어 주세요.';
  if (name.length > realNameMaxLength) return '이름은 $realNameMaxLength자까지 적을 수 있어요.';
  return null;
}

/// 새 비밀번호 확인 (이메일 회원가입, 2026-12-10): 8~64자, 영문과 숫자를 섞고, 빈칸 없이,
/// 같은 글자만 되풀이(aaaa1111)하거나 이메일 아이디를 그대로 넣지 않게. 문제가 있으면 안내 문구, 괜찮으면 null.
String? validateNewPassword(String? value, {String email = ''}) {
  final password = value ?? '';
  if (password.isEmpty) return '비밀번호를 입력해 주세요.';
  if (password.contains(RegExp(r'\s'))) return '비밀번호에는 빈칸을 넣을 수 없어요.';
  if (password.length < 8) return '비밀번호는 8자 이상이어야 합니다.';
  if (password.length > 64) return '비밀번호는 64자까지 적을 수 있어요.';
  if (!password.contains(RegExp(r'[A-Za-z]')) || !password.contains(RegExp(r'[0-9]'))) {
    return '영문과 숫자를 섞어 주세요.';
  }
  if (password.split('').toSet().length < 4) return '더 다양한 글자를 섞어 주세요.';
  final id = email.trim().split('@').first.toLowerCase();
  if (id.length >= 4 && password.toLowerCase().contains(id)) return '이메일 아이디가 들어가지 않게 적어 주세요.';
  return null;
}

/// 화면에 보일 이름: 실명, 없으면(가입을 마치기 전 예전 계정) 예전 닉네임. 둘 다 없으면 null.
String? displayNameOf(Map<String, dynamic>? userData) {
  for (final key in const ['name', 'nickname']) {
    final value = userData?[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}

/// 가입에 필요한 것을 다 했는지
class MemberProfileStatus {
  final bool hasName;
  final bool hasPreferences;

  /// 취향은 있지만 예전 설문(2026-12-03 설문 바꾸기 전: 분위기, '게임·오락' 같은 활동)으로 고른 것.
  /// 가입할 때처럼 새 설문(칸별 자리 조건·활동 세분화)으로 한 번 다시 골라야 가입이 끝난 것으로 본다.
  final bool preferencesOutdated;

  /// 저장된 내 취향 (다시 고를 때 고른 적 있는 답을 미리 채운다). 없으면 null
  final UserPreferences? preferences;

  /// 개인정보 동의 (2026-12-08 보안 점검). 지금 문구로 동의해야 가입이 끝난 것으로 본다.
  final ConsentStatus consent;

  const MemberProfileStatus({
    required this.hasName,
    required this.hasPreferences,
    this.preferencesOutdated = false,
    this.preferences,
    this.consent = const ConsentStatus(version: ConsentService.currentVersion, health: true),
  });

  /// users/{uid} 문서 내용으로 (문서가 없으면 null → 둘 다 없음)
  factory MemberProfileStatus.of(Map<String, dynamic>? userData) {
    final name = userData?['name'];
    final raw = userData?['preferences'];
    final map = raw is Map ? Map<String, dynamic>.from(raw) : null;
    return MemberProfileStatus(
      hasName: name is String && name.trim().isNotEmpty,
      hasPreferences: map != null,
      preferencesOutdated: map != null && !UserPreferences.isCurrentMap(map),
      preferences: map == null ? null : UserPreferences.fromMap(map),
      consent: ConsentStatus.fromUserData(userData),
    );
  }

  /// 취향 단계를 거쳐야 하는지 (취향이 없거나 예전 설문으로 고른 것)
  bool get needsPreferences => !hasPreferences || preferencesOutdated;

  /// 개인정보 동의를 (다시) 받아야 하는지
  bool get needsConsent => !consent.isCurrent;

  bool get isComplete => hasName && !needsPreferences && !needsConsent;
}

class MemberProfileService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  /// 이번 실행에서 가입을 마친 것으로 확인한 계정. 코스를 만들 때마다 다시 읽지 않게 기억한다.
  static String? _completeUid;

  bool isKnownComplete(String uid) => _completeUid == uid;

  void markComplete(String uid) => _completeUid = uid;

  /// 지금 로그인한 회원의 가입 상태. 회원이 아니면(로그아웃·모임 게스트) 예외.
  Future<MemberProfileStatus> load() async {
    final user = _auth.currentUser;
    if (user == null || user.isAnonymous) {
      throw Exception('로그인이 필요한 기능입니다.');
    }
    final ref = _firestore.collection('users').doc(user.uid);
    final snapshot = await ref.get();
    final data = snapshot.data();
    // 2026-12-08 보안 점검: 이메일은 로그인 서비스(Firebase 인증)에만 두고 회원 문서에는 두지 않는다.
    // 예전에 저장한 것은 여기서 지운다 (본인 문서라 앱이 지울 수 있다)
    if (data != null && data.containsKey('email')) {
      try {
        await ref.update({'email': FieldValue.delete()});
      } catch (e) {
        // 다음에 다시 지운다
      }
    }
    return MemberProfileStatus.of(data);
  }
}
