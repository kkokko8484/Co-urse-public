import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../app_colors.dart';
import '../data/food_catalog.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/google_web_login.dart';
import '../services/invite_link_service.dart';
import '../services/member_profile.dart';
import '../services/place_conditions.dart';
import '../services/screen_restore.dart';
import '../web/web_bridge.dart' show inKakaoTalkBrowser, openOutsideKakaoTalk;
import '../widgets/brand_logos.dart';
import '../widgets/login_prompt.dart';
import '../widgets/tab_header.dart';
import 'my_preferences_screen.dart';
import 'privacy_settings_screen.dart';
import 'profile_edit_screen.dart';
import 'sign_up_flow.dart';
import 'visited_places_screen.dart';

/// 마이페이지: 연한 회색 바탕 위 흰 카드들.
/// 프로필 카드(사진·실명·이메일·로그인 방법·개인정보 수정) → 내 취향 카드 → 로그아웃
class MyPageScreen extends StatelessWidget {
  const MyPageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final authService = AuthService();

    // 일정 탭과 같은 구조: 맨 위 흰 제목 줄(고정) + 회색 바탕 위 흰 카드들
    return Scaffold(
      backgroundColor: AppColors.surface,
      body: Column(
        children: [
          const TabHeader(title: '마이페이지'),
          Expanded(child: StreamBuilder<User?>(
          stream: authService.authStateChanges,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }

            final user = snapshot.data;

            // 모임 참여용 게스트(익명) 계정은 로그인 전 화면을 보여준다. (흰 바탕, 일정 탭과 같은 모양)
            if (user == null || user.isAnonymous) {
              return LoginPrompt(
                kind: LoginPromptKind.profile,
                onLogin: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AuthScreen(isSignUp: false)),
                ),
                onSignUp: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AuthScreen(isSignUp: true)),
                ),
              );
            }

            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('users')
                  .doc(user.uid)
                  .snapshots(),
              builder: (context, userSnapshot) {
                final userData = userSnapshot.data?.data();
                // 가입할 때 적은 실명 (member_profile.dart)
                final name = displayNameOf(userData) ?? '사용자';
                // 2026-12-08 보안 점검: 이메일은 로그인 서비스에만 둔다 (회원 문서에 저장하지 않는다). 카카오 계정은 없을 수 있다.
                final email = user.email ?? '';
                final photoUrl = user.photoURL ?? userData?['profileImage'] as String?;

                return ListView(
                  padding: _listPadding,
                  children: [
                    _ProfileCard(
                      name: name,
                      email: email,
                      photoUrl: photoUrl,
                      loginMethod: _loginMethodOf(user, userData),
                      onEdit: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const ProfileEditScreen()),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _PreferenceCard(
                      preferences: userData?['preferences'] is Map<String, dynamic>
                          ? UserPreferences.fromMap(
                              userData!['preferences'] as Map<String, dynamic>,
                            )
                          : null,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const MyPreferencesScreen()),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 후기를 남긴 코스와 장소, 다시 안 넣는 곳 (다녀온 코스 기억하기, 2026-12-03)
                    _MenuRow(
                      icon: Icons.history_rounded,
                      label: '다녀온 곳',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const VisitedPlacesScreen()),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 동의 내용·처리방침·건강 정보 동의 (2026-12-08 보안 점검)
                    _MenuRow(
                      icon: Icons.privacy_tip_outlined,
                      label: '개인정보',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const PrivacySettingsScreen()),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _MenuRow(
                      icon: Icons.logout_rounded,
                      label: '로그아웃',
                      onTap: () => _signOut(context, authService),
                    ),
                  ],
                );
              },
            );
          },
          )),
        ],
      ),
    );
  }

  /// 제목 줄 아래 카드 목록 여백 (일정 탭 로그인 안내와 같은 자리)
  static const EdgeInsets _listPadding = EdgeInsets.fromLTRB(20, 16, 20, 28);

  /// 어떤 방법으로 로그인했는지 (프로필 카드의 작은 줄). 모르면 null
  static String? _loginMethodOf(User user, Map<String, dynamic>? userData) {
    if (userData?['provider'] == 'kakao' || user.uid.startsWith('kakao:')) return '카카오';
    final providers = user.providerData.map((info) => info.providerId).toSet();
    if (providers.contains('google.com')) return 'Google';
    if (providers.contains('password')) return '이메일';
    return null;
  }

  static Future<void> _signOut(BuildContext context, AuthService authService) async {
    try {
      await authService.signOut();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('로그아웃되었습니다.')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('로그아웃 실패: $e')),
      );
    }
  }
}

/// 로그인·회원가입 화면 (이메일·구글·카카오).
/// 로그인한 뒤 실명·취향이 없으면(새 가입, 예전 계정) 가입 마무리(sign_up_flow.dart)를 이 화면 위에 띄운다.
/// 가입까지 마쳐야 true로 닫히므로, 이 화면을 연 쪽은 닫힌 뒤 하던 일을 그대로 이어가면 된다.
class AuthScreen extends StatefulWidget {
  final bool isSignUp;

  const AuthScreen({
    super.key,
    required this.isSignUp,
  });

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passwordConfirmController = TextEditingController();
  final _nameController = TextEditingController();

  final AuthService _authService = AuthService();

  // Google 웹 OAuth 클라이언트 ID
  static const String _serverClientId =
      '743864649990-qbncp6ub1a0etk7ptfems4l949oip49r.apps.googleusercontent.com';

  // Google 로그인을 최초 한 번만 초기화합니다.
  static Future<void>? _googleSignInInitialization;

  static Future<void> _initializeGoogleSignIn() {
    return _googleSignInInitialization ??= GoogleSignIn.instance.initialize(
      serverClientId: _serverClientId,
    );
  }

  late bool _isSignUp = widget.isSignUp;
  bool _isLoading = false;
  bool _obscurePassword = true;
  bool _obscurePasswordConfirm = true;

  /// 웹: 로그인 창(아이폰 사파리는 새 탭)만 기다리는 중. 사용자가 그 탭을 둔 채 이 탭으로 돌아올 수 있어서
  /// 이때는 버튼을 막지 않는다 (2026-12-09). 다시 누르면 앞의 시도는 취소로 끝나고 새로 연다
  /// (구글은 Firebase가 앞의 창을 닫고, 카카오는 같은 창에 새 로그인 주소를 연다: web_bridge_web.dart openLoginPopup).
  /// 전에는 그 탭을 닫을 때까지(카카오는 최대 10분) 로그인 버튼이 모두 막혀 있었다.
  bool _waitingWindow = false;

  /// 로그인을 누른 차례. 앞의 시도가 늦게 끝나도 지금 시도의 화면 상태를 바꾸지 않게
  int _attempt = 0;

  /// 버튼을 막을 때: 로그인을 처리하는 중이고, 로그인 창만 기다리는 중이 아닐 때
  bool get _locked => _isLoading && !_waitingWindow;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _passwordConfirmController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  /// 모임에 게스트(익명)로 참여 중이면 같은 uid에 구글 계정을 연결해서 모임 기록을 유지한다.
  /// 그 구글 계정이 이미 다른 회원이면 그냥 그 계정으로 로그인한다.
  Future<UserCredential> _signInOrLinkGuest(AuthCredential credential) async {
    final current = FirebaseAuth.instance.currentUser;

    if (current != null && current.isAnonymous) {
      try {
        return await current.linkWithCredential(credential);
      } on FirebaseAuthException catch (e) {
        if (e.code != 'credential-already-in-use') rethrow;
      }
    }

    return FirebaseAuth.instance.signInWithCredential(credential);
  }

  /// 앱: 구글 로그인 SDK로 인증 → Firebase 로그인 (게스트면 연결)
  Future<UserCredential> _googleNativeSignIn() async {
    await _initializeGoogleSignIn();

    final googleUser = await GoogleSignIn.instance.authenticate();
    final idToken = googleUser.authentication.idToken;

    if (idToken == null) {
      throw Exception('Google 인증 토큰을 가져오지 못했습니다.');
    }

    return _signInOrLinkGuest(GoogleAuthProvider.credential(idToken: idToken));
  }

  Future<void> _showGoogleBlockedInKakaoTalk() => showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          content: const Text(
            '카카오톡 안에서는 구글이 로그인을 막아요.\n'
            '사파리 같은 브라우저로 열어서 로그인하거나, 여기서 카카오로 로그인해 주세요.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('닫기'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                // 초대·코스 링크로 왔으면 그 링크로 연다 (지금 주소에는 초대 코드가 없다, invite_link_service.dart)
                openOutsideKakaoTalk(url: InviteLinkService.instance.reopenLink());
              },
              child: const Text('브라우저로 열기'),
            ),
          ],
        ),
      );

  /// 웹: Firebase 구글 로그인 팝업 (아이폰 사파리에서는 새 탭). 게스트면 같은 계정에 연결한다.
  /// 버튼을 누른 그 순간(첫 await 전)에 팝업을 열어야 브라우저가 막지 않는다.
  Future<UserCredential> _googlePopupSignIn() async {
    final provider = GoogleAuthProvider();
    final current = FirebaseAuth.instance.currentUser;
    if (current != null && current.isAnonymous) {
      try {
        return await current.linkWithPopup(provider);
      } on FirebaseAuthException catch (e) {
        final existing = e.credential;
        if (e.code != 'credential-already-in-use' || existing == null) rethrow;
        return FirebaseAuth.instance.signInWithCredential(existing);
      }
    }
    return FirebaseAuth.instance.signInWithPopup(provider);
  }

  /// 웹(폰 브라우저): 이 탭에서 구글 로그인 화면으로 간다 (리디렉션, google_web_login.dart). 게스트면 같은 계정에 연결한다
  /// (그 구글 계정이 이미 회원이면 돌아온 뒤 그 계정으로 로그인한다: AuthService.finishGoogleRedirect).
  /// 이 기다림은 끝나지 않는다 (페이지가 떠난다). 돌아온 앱이 로그인을 마저 끝낸다 (kakao_login_resume.dart)
  Future<void> _googleRedirectSignIn() {
    final provider = GoogleAuthProvider();
    final current = FirebaseAuth.instance.currentUser;
    if (current != null && current.isAnonymous) return current.linkWithRedirect(provider);
    return FirebaseAuth.instance.signInWithRedirect(provider);
  }

  // Google 로그인
  Future<void> _signInWithGoogle() async {
    if (_locked) return;
    // 웹: 카톡으로 받은 링크를 카톡 안 브라우저에서 열면 구글이 로그인을 막는다(403 disallowed_useragent).
    // 그래서 팝업을 열지 않고, 브라우저로 다시 열거나 카카오로 로그인하라고 알린다 (2026-12-09)
    if (kIsWeb && inKakaoTalkBrowser) {
      await _showGoogleBlockedInKakaoTalk();
      return;
    }

    final attempt = ++_attempt;
    // 웹: 폰 브라우저는 이 탭에서 구글 로그인 화면에 다녀오고(리디렉션), 컴퓨터는 팝업 (google_web_login.dart, 2026-12-09)
    final redirect = GoogleWebLogin.useRedirect;
    // 웹: 페이지가 다시 열렸을 때 구글에 다녀온 것인지 알 수 있게 그때 계정과 함께 적어 둔다
    // (기다리지 않고 바로 적으므로 팝업은 여전히 누른 그 순간에 열린다)
    if (kIsWeb) {
      GoogleWebLogin.markPending(
        redirect: redirect,
        fromUid: FirebaseAuth.instance.currentUser?.uid ?? '',
      );
    }
    setState(() {
      _isLoading = true;
      _waitingWindow = kIsWeb;
    });

    try {
      if (redirect) {
        // 돌아오면 보던 화면을 되살리게 지금 화면들을 바로 적어 둔다 (screen_restore.dart, 로그인한 계정으로 바뀌어도 되살린다)
        ScreenRestore.instance.saveNow();
        await _googleRedirectSignIn();
        return;
      }
      final userCredential =
          kIsWeb ? await _googlePopupSignIn() : await _googleNativeSignIn();
      if (attempt == _attempt) {
        if (kIsWeb) GoogleWebLogin.clearPending();
        if (mounted) setState(() => _waitingWindow = false);
      }

      final user = userCredential.user;

      if (user == null) {
        throw Exception('로그인 사용자 정보를 가져오지 못했습니다.');
      }

      // 신규 사용자일 때만 회원 문서를 만든다 (구글에 다녀온 뒤 이어 받기와 같다)
      await _authService.saveGoogleMember(user);

      if (!mounted) return;

      await _finish();
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;

      // 웹 팝업을 닫았거나 구글 화면에서 취소했으면 아무 말 없이 그대로 둔다.
      final message = AuthService.googleErrorMessage(e.code);
      if (message == null) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (e) {
      if (!mounted) return;

      if (e is GoogleSignInException &&
          e.code == GoogleSignInExceptionCode.canceled) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Google 로그인 실패: $e')),
      );
    } finally {
      // 앞의 시도(다시 눌러서 취소된 것)가 늦게 끝나면 지금 시도의 상태는 그대로 둔다
      if (attempt == _attempt) {
        if (kIsWeb) GoogleWebLogin.clearPending();
        if (mounted) {
          setState(() {
            _isLoading = false;
            _waitingWindow = false;
          });
        }
      }
    }
  }

  // 카카오 로그인: 카카오 인증 → 서버 확인 → Firebase 로그인 (services/auth_service.dart)
  Future<void> _signInWithKakao() async {
    if (_locked) return;

    final attempt = ++_attempt;
    if (kIsWeb) GoogleWebLogin.clearPending();
    setState(() {
      _isLoading = true;
      _waitingWindow = kIsWeb;
    });

    try {
      final isNewUser = await _authService.signInWithKakao(
        // 로그인 창이 끝나고 서버가 확인하는 동안에는 버튼을 막는다
        onWindowDone: () {
          if (mounted && attempt == _attempt) setState(() => _waitingWindow = false);
        },
      );
      // 카카오 화면에서 취소했으면 아무 말 없이 그대로 둔다.
      if (isNewUser == null || !mounted) return;

      await _finish();
    } catch (e) {
      if (!mounted) return;

      debugPrint('카카오 로그인 실패: $e');
      // 웹: 팝업이 막혔으면 그 말을 그대로 (web_bridge_web.dart openLoginPopup)
      final message = e is StateError
          ? e.message
          : e is FirebaseFunctionsException
          ? (e.code == 'unavailable'
              ? '네트워크 연결을 확인해 주세요.'
              : '카카오 로그인을 확인하지 못했어요. 잠시 후 다시 시도해 주세요.')
          : e is FirebaseAuthException && e.code == 'network-request-failed'
              ? '네트워크 연결을 확인해 주세요.'
              : '카카오 로그인에 실패했어요. 다시 시도해 주세요.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } finally {
      if (mounted && attempt == _attempt) {
        setState(() {
          _isLoading = false;
          _waitingWindow = false;
        });
      }
    }
  }

  /// 로그인/가입 성공 후: 실명·취향이 없으면 가입 마무리(이름 → 취향)를 이 화면 위에 띄운다. (필수)
  /// 다 마치면(이미 마친 회원 포함) 이 화면을 true로 닫는다.
  /// 도중에 그만두면 로그아웃된 채 이 화면에 남는다. 계정은 이미 만들어졌으므로 로그인 모드로 바꿔 두면
  /// 같은 이메일·비밀번호로 [로그인]만 누르면 남은 단계부터 이어서 할 수 있다.
  Future<void> _finish() async {
    final completed = await completeSignUp(context);
    if (!mounted) return;

    if (!completed) {
      setState(() => _isSignUp = false);
      return;
    }

    Navigator.of(context).pop(true);
  }

  /// 비밀번호 재설정 메일 보내기: 적어 둔 이메일을 채운 창에서 확인받고 보낸다
  Future<void> _resetPassword() async {
    final controller = TextEditingController(text: _emailController.text.trim());
    final email = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('비밀번호 재설정'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('가입한 이메일로 비밀번호를 새로 정하는 메일을 보내 드려요.', style: AppText.caption),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              autofocus: controller.text.isEmpty,
              decoration: const InputDecoration(hintText: 'example@email.com'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('취소')),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('메일 보내기'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (email == null || !mounted) return;
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('올바른 이메일 형식을 입력해 주세요.')));
      return;
    }
    try {
      await _authService.sendPasswordReset(email);
      if (!mounted) return;
      // 계정이 있는지는 알려 주지 않는다 (남의 가입 여부를 알아내지 못하게)
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$email로 가입했다면 비밀번호 재설정 메일이 곧 도착해요.')),
      );
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      final message = switch (e.code) {
        'invalid-email' => '이메일 형식이 올바르지 않습니다.',
        'network-request-failed' => '네트워크 연결을 확인해 주세요.',
        'too-many-requests' => '시도가 너무 많아요. 잠시 뒤 다시 해 주세요.',
        // 가입하지 않은 이메일이어도 같은 안내 (계정 있는지 숨김)
        'user-not-found' => '$email로 가입했다면 비밀번호 재설정 메일이 곧 도착해요.',
        _ => '메일을 보내지 못했어요. 잠시 뒤 다시 해 주세요.',
      };
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  // 이메일 로그인 및 회원가입
  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_locked) return;

    final attempt = ++_attempt;
    if (kIsWeb) GoogleWebLogin.clearPending();
    setState(() {
      _isLoading = true;
      _waitingWindow = false;
    });

    try {
      if (_isSignUp) {
        await _authService.signUp(
          email: _emailController.text,
          password: _passwordController.text,
          name: _nameController.text,
        );
      } else {
        await _authService.signIn(
          email: _emailController.text,
          password: _passwordController.text,
        );
      }

      if (!mounted) return;

      // 가입은 이어지는 취향 단계까지 마쳐야 끝나므로, 끝났다는 안내는 마지막 단계(avoid_screen.dart)가 한다.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            !_isSignUp
                ? '로그인되었습니다.'
                : _authService.lastVerificationSent
                    ? '${_emailController.text.trim()}로 가입 확인 메일을 보냈어요.'
                    : '가입되었습니다.',
          ),
        ),
      );

      await _finish();
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;

      String message;

      switch (e.code) {
        case 'email-already-in-use':
          message = '이미 가입된 이메일입니다.';
          break;
        case 'invalid-email':
          message = '이메일 형식이 올바르지 않습니다.';
          break;
        case 'weak-password':
        case 'password-does-not-meet-requirements':
          message = '영문과 숫자를 섞어 8자 이상으로 적어 주세요.';
          break;
        case 'user-not-found':
        case 'wrong-password':
        case 'invalid-credential':
          message = '이메일 또는 비밀번호가 올바르지 않습니다.';
          break;
        case 'network-request-failed':
          message = '네트워크 연결을 확인해 주세요.';
          break;
        case 'too-many-requests':
          message = '시도가 너무 많아요. 잠시 뒤 다시 해 주세요.';
          break;
        default:
          message = '인증에 실패했습니다. 다시 시도해 주세요.';
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isSignUp
                ? '회원가입에 실패했습니다. 다시 시도해 주세요.'
                : '로그인에 실패했습니다. 다시 시도해 주세요.',
          ),
        ),
      );
    } finally {
      if (mounted && attempt == _attempt) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(_isSignUp ? '회원가입' : '로그인'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 로고 위아래 빈칸을 눈으로 보기에 같게 맞춘다 (2026-11-25): 위는 화면 여백 24 + 16, 아래는 40.
                // Pretendard 44 글자는 글자 상자 안 위·아래 여백이 거의 같아서, 이렇게 두면 앱바~로고, 로고~구글 버튼이 둘 다 약 55dp가 된다.
                // (전에는 24·32라 위 63dp, 아래 47dp로 위가 넓어 보였다. 전체 높이는 그대로)
                const SizedBox(height: 16),
                // 스플래시와 같은 로고 글자, 색만 주황. 로그인인지 회원가입인지는 앱바 제목이 알려 준다.
                Text(
                  'Co:urse',
                  textAlign: TextAlign.center,
                  style: AppText.logo.copyWith(color: AppColors.primary),
                ),
                const SizedBox(height: 40),

                // Google 로그인 버튼
                SizedBox(
                  height: 50,
                  child: OutlinedButton.icon(
                    onPressed: _locked ? null : _signInWithGoogle,
                    icon: const GoogleLogo(),
                    label: const _SocialLoginLabel(_SocialLoginLabel.google),
                  ),
                ),
                const SizedBox(height: 12),

                // 카카오 로그인 버튼
                SizedBox(
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: _locked ? null : _signInWithKakao,
                    icon: const KakaoLogo(),
                    label: const _SocialLoginLabel(_SocialLoginLabel.kakao),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFFEE500),
                      foregroundColor: AppColors.textPrimary,
                      elevation: 0,
                    ),
                  ),
                ),
                const SizedBox(height: 20),

                const Row(
                  children: [
                    Expanded(child: Divider()),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        '또는 이메일로',
                        style: AppText.small,
                      ),
                    ),
                    Expanded(child: Divider()),
                  ],
                ),
                const SizedBox(height: 20),

                if (_isSignUp) ...[
                  const Text(
                    '이름',
                    style: AppText.bodyStrong,
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    '모임에서 친구들이 알아볼 수 있게 실명으로 적어 주세요.',
                    style: AppText.caption,
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _nameController,
                    textInputAction: TextInputAction.next,
                    maxLength: realNameMaxLength,
                    decoration: const InputDecoration(
                      hintText: '예: 홍길동',
                      counterText: '',
                    ),
                    validator: validateRealName,
                  ),
                  const SizedBox(height: 20),
                ],

                const Text(
                  '이메일',
                  style: AppText.bodyStrong,
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _emailController,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    hintText: 'example@email.com',
                  ),
                  validator: (value) {
                    final email = value?.trim() ?? '';

                    if (email.isEmpty) {
                      return '이메일을 입력해 주세요.';
                    }

                    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                        .hasMatch(email)) {
                      return '올바른 이메일 형식을 입력해 주세요.';
                    }

                    return null;
                  },
                ),
                const SizedBox(height: 20),

                const Text(
                  '비밀번호',
                  style: AppText.bodyStrong,
                ),
                // 가입이면 규칙을 이름 칸처럼 한 줄로 알려 준다 (2026-12-10)
                if (_isSignUp) ...[
                  const SizedBox(height: 2),
                  const Text(
                    '영문과 숫자를 섞어 8자 이상으로 적어 주세요.',
                    style: AppText.caption,
                  ),
                ],
                const SizedBox(height: 8),
                TextFormField(
                  controller: _passwordController,
                  obscureText: _obscurePassword,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: _isSignUp ? TextInputAction.next : TextInputAction.done,
                  onFieldSubmitted: (_) {
                    if (!_isSignUp && !_locked) _submit();
                  },
                  decoration: InputDecoration(
                    hintText: '비밀번호를 입력해 주세요.',
                    suffixIcon: IconButton(
                      onPressed: () {
                        setState(() {
                          _obscurePassword = !_obscurePassword;
                        });
                      },
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                  validator: (value) {
                    if (value == null || value.isEmpty) {
                      return '비밀번호를 입력해 주세요.';
                    }

                    if (_isSignUp) return validateNewPassword(value, email: _emailController.text);

                    return null;
                  },
                ),

                // 회원가입: 비밀번호 확인 (2026-12-10 사용자 요청 "진짜 회원가입처럼")
                if (_isSignUp) ...[
                  const SizedBox(height: 20),
                  const Text(
                    '비밀번호 확인',
                    style: AppText.bodyStrong,
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _passwordConfirmController,
                    obscureText: _obscurePasswordConfirm,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) {
                      if (!_locked) _submit();
                    },
                    decoration: InputDecoration(
                      hintText: '비밀번호를 한 번 더 입력해 주세요.',
                      suffixIcon: IconButton(
                        onPressed: () {
                          setState(() {
                            _obscurePasswordConfirm = !_obscurePasswordConfirm;
                          });
                        },
                        icon: Icon(
                          _obscurePasswordConfirm
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                      ),
                    ),
                    validator: (value) {
                      if (value == null || value.isEmpty) {
                        return '비밀번호를 한 번 더 입력해 주세요.';
                      }
                      if (value != _passwordController.text) {
                        return '비밀번호가 서로 다릅니다.';
                      }
                      return null;
                    },
                  ),
                ],
                // 로그인: 비밀번호를 잊었을 때 재설정 메일 (2026-12-10)
                if (!_isSignUp)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _locked ? null : _resetPassword,
                      child: const Text('비밀번호를 잊으셨나요?'),
                    ),
                  ),
                SizedBox(height: _isSignUp ? 28 : 12),

                SizedBox(
                  height: 56,
                  child: ElevatedButton(
                    onPressed: _locked ? null : _submit,
                    style: ElevatedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: _locked
                        ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                        : Text(
                      _isSignUp ? '회원가입' : '로그인',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                TextButton(
                  onPressed: _locked
                      ? null
                      : () {
                    // 같은 화면에서 전환해야 이 화면을 연 쪽(예: 일정 저장)이
                    // 로그인/회원가입이 끝날 때까지 기다릴 수 있다.
                    _passwordConfirmController.clear();
                    setState(() => _isSignUp = !_isSignUp);
                  },
                  child: Text(
                    _isSignUp
                        ? '이미 계정이 있으신가요? 로그인'
                        : '아직 계정이 없으신가요? 회원가입',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 구글·카카오 버튼 글자
///
/// 버튼은 '로고+글자' 묶음을 가운데 정렬하는데, 두 글자 길이가 달라 묶음 폭이 다르면 로고 위치가 어긋난다.
/// 그래서 두 버튼 모두 더 긴 글자 폭을 차지하게 해서(안 보이는 글자로 자리만 잡기) 로고가 세로로 한 줄에 서게 한다.
class _SocialLoginLabel extends StatelessWidget {
  const _SocialLoginLabel(this.text);

  final String text;

  static const google = 'Google 계정으로 계속하기';
  static const kakao = '카카오 계정으로 계속하기';

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: AlignmentDirectional.centerStart,
      children: [
        for (final label in const [google, kakao])
          Visibility(
            visible: false,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: Text(label, style: AppText.bodyStrong),
          ),
        Text(text, style: AppText.bodyStrong),
      ],
    );
  }
}

// ── 마이페이지 화면 조각들 (화면 모양만 그린다. 데이터와 동작은 MyPageScreen이 넘겨준다) ──

/// 흰 카드 공통: 둥근 모서리 + 아주 옅은 그림자 (회색 바탕에서 살짝 떠 보이게)
const List<BoxShadow> _myPageCardShadow = [
  BoxShadow(color: Color(0x0D000000), blurRadius: 24, offset: Offset(0, 8)),
];

/// 다른 탭과 같은 자리·크기의 맨 위 제목
/// 프로필 카드: 가운데 정렬 사진 · 실명 · 이메일 · 로그인 방법, 아래 주황 알약 버튼
class _ProfileCard extends StatelessWidget {
  /// 가입할 때 적은 실명
  final String name;
  final String email;
  final String? photoUrl;

  /// '카카오' / 'Google' / '이메일'. 모르면 null (줄을 숨긴다)
  final String? loginMethod;
  final VoidCallback onEdit;

  const _ProfileCard({
    required this.name,
    required this.email,
    required this.photoUrl,
    required this.loginMethod,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        boxShadow: _myPageCardShadow,
      ),
      child: Column(
        children: [
          _Avatar(photoUrl: photoUrl, name: name),
          const SizedBox(height: 14),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: AppText.title3,
          ),
          if (email.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              email,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: AppText.caption,
            ),
          ],
          if (loginMethod != null) ...[
            const SizedBox(height: 6),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.verified_user_rounded, size: 14, color: AppColors.primary),
                const SizedBox(width: 4),
                Text('$loginMethod로 로그인', style: AppText.small),
              ],
            ),
          ],
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined, size: 17),
            // 글자 모양은 Text에 준다 (버튼의 textStyle로 주면 앱 글꼴이 빠진다)
            label: const Text('개인정보 수정', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: const StadiumBorder(),
              elevation: 0,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 22),
            ),
          ),
        ],
      ),
    );
  }
}

/// 동그란 프로필 사진 (흰 테두리 + 옅은 그림자). 사진이 없으면 이름 첫 글자.
class _Avatar extends StatelessWidget {
  final String? photoUrl;
  final String name;

  const _Avatar({required this.photoUrl, required this.name});

  static const double size = 80;

  @override
  Widget build(BuildContext context) {
    final url = photoUrl;
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(3),
      decoration: const BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Color(0x1F000000), blurRadius: 16, offset: Offset(0, 6))],
      ),
      child: ClipOval(
        child: url != null && url.isNotEmpty
            ? Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _initial())
            : _initial(),
      ),
    );
  }

  Widget _initial() {
    final trimmed = name.trim();
    return Container(
      color: AppColors.primary,
      alignment: Alignment.center,
      child: Text(
        trimmed.isEmpty ? '?' : trimmed.characters.first,
        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: Colors.white),
      ),
    );
  }
}

/// 내 취향: 아래 로그아웃 줄과 같은 모양의 간결한 줄.
/// 좋아하는 것 한 줄, 피하고 싶은 것 한 줄 (길면 …). 누르면 내 취향 화면.
class _PreferenceCard extends StatelessWidget {
  final UserPreferences? preferences;
  final VoidCallback onTap;

  const _PreferenceCard({required this.preferences, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final saved = preferences;
    final likes = saved == null
        ? const <String>[]
        : [
            // 순위대로 '한식(국물요리)', '일식' (2026-12-08)
            ...FoodCatalog.displayList(saved.foodTypes, withRank: false),
            for (final v in saved.conditions) PlaceConditions.describeShown([v]),
            ...saved.activities,
            ...saved.priorities,
            if (saved.budget != null && saved.budget!.isNotEmpty) saved.budget!,
          ];
    final avoids = saved == null
        ? const <String>[]
        : [
            ...saved.dietaryRestrictions,
            if (saved.dietaryNote.trim().isNotEmpty) saved.dietaryNote.trim(),
            ...saved.avoidFactors,
          ];
    final empty = likes.isEmpty && avoids.isEmpty;
    final radius = BorderRadius.circular(AppRadius.lg);

    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: radius, boxShadow: _myPageCardShadow),
      child: Material(
        color: Colors.white,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: Row(
              children: [
                const Icon(Icons.favorite_border_rounded, size: 22, color: AppColors.textPrimary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('내 취향', style: AppText.body),
                      if (empty)
                        const Text(
                          '설문 없이 바로 추천받아요',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.caption,
                        ),
                      if (likes.isNotEmpty)
                        Text(
                          likes.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.caption,
                        ),
                      if (avoids.isNotEmpty)
                        Row(
                          children: [
                            const Icon(Icons.block_rounded, size: 12, color: AppColors.textTertiary),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                avoids.join(', '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.caption.copyWith(color: AppColors.textTertiary),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (empty)
                  Text(
                    '등록하기',
                    style: AppText.caption.copyWith(fontWeight: FontWeight.w600, color: AppColors.primary),
                  ),
                const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 흰 줄 메뉴 (아이콘 · 이름 · 꺾쇠)
class _MenuRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _MenuRow({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadius.lg);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: radius, boxShadow: _myPageCardShadow),
      child: Material(
        color: Colors.white,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: Row(
              children: [
                Icon(icon, size: 22, color: AppColors.textPrimary),
                const SizedBox(width: 12),
                Expanded(child: Text(label, style: AppText.body)),
                const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
