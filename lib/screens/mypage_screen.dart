import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:kakao_flutter_sdk_user/kakao_flutter_sdk_user.dart' as kakao;

import '../app_colors.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/preference_service.dart';
import '../widgets/primary_button.dart';
import 'my_preferences_screen.dart';
import 'profile_edit_screen.dart';
import 'welcome_preferences_screen.dart';

class MyPageScreen extends StatelessWidget {
  const MyPageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final authService = AuthService();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        // 탭 제목은 일정 탭처럼 왼쪽 위에 크게
        centerTitle: false,
        titleSpacing: 20,
        toolbarHeight: 64,
        title: const Text('마이페이지', style: AppText.tabTitle),
      ),
      body: StreamBuilder<User?>(
        stream: authService.authStateChanges,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          final user = snapshot.data;

          // 모임 참여용 게스트(익명) 계정은 로그인 전 화면을 보여준다.
          if (user == null || user.isAnonymous) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.account_circle_outlined,
                      size: 76,
                      color: AppColors.primary,
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      '로그인이 필요해요',
                      style: AppText.title2,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '로그인하고 나만의 코스와 일정을 관리해 보세요.',
                      textAlign: TextAlign.center,
                      style: AppText.label,
                    ),
                    const SizedBox(height: 24),
                    PrimaryButton(
                      label: '로그인',
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                            const AuthScreen(isSignUp: false),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    TextButton(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                            const AuthScreen(isSignUp: true),
                          ),
                        );
                      },
                      child: const Text('아직 계정이 없으신가요? 회원가입'),
                    ),
                  ],
                ),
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
              final nickname = userData?['nickname'] as String? ?? '사용자';

              return ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 30,
                          backgroundColor: AppColors.primarySoft,
                          backgroundImage: user.photoURL != null
                              ? NetworkImage(user.photoURL!)
                              : null,
                          child: user.photoURL == null
                              ? const Icon(
                            Icons.person,
                            size: 34,
                            color: AppColors.primary,
                          )
                              : null,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                nickname,
                                style: AppText.title3,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                user.email ?? '',
                                style: AppText.caption,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  _PreferenceSummaryCard(
                    preferences: userData?['preferences']
                            is Map<String, dynamic>
                        ? UserPreferences.fromMap(
                            userData!['preferences'] as Map<String, dynamic>,
                          )
                        : null,
                  ),
                  const SizedBox(height: 20),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: const Icon(Icons.manage_accounts_outlined,
                        color: AppColors.textSecondary),
                    title: const Text('개인정보 수정', style: AppText.body),
                    trailing: const Icon(Icons.chevron_right,
                        color: AppColors.textTertiary),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const ProfileEditScreen(),
                      ),
                    ),
                  ),
                  const Divider(),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: const Icon(Icons.logout,
                        color: AppColors.textSecondary),
                    title: const Text('로그아웃', style: AppText.body),
                    trailing: const Icon(Icons.chevron_right,
                        color: AppColors.textTertiary),
                    onTap: () async {
                      try {
                        await authService.signOut();

                        if (!context.mounted) return;

                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('로그아웃되었습니다.'),
                          ),
                        );
                      } catch (e) {
                        if (!context.mounted) return;

                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('로그아웃 실패: $e')),
                        );
                      }
                    },
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// 마이페이지에 바로 보이는 '내 취향' 요약.
/// 코스를 만들 때 '기존 내 취향으로 추천받기'에 쓰이는 값이다.
class _PreferenceSummaryCard extends StatelessWidget {
  final UserPreferences? preferences;

  const _PreferenceSummaryCard({required this.preferences});

  @override
  Widget build(BuildContext context) {
    final saved = preferences;
    final lines = saved?.summaryLines ?? const <String>[];

    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const MyPreferencesScreen(),
        ),
      ),
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.favorite, size: 18, color: AppColors.primary),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    '내 취향',
                    style: AppText.headline,
                  ),
                ),
                Text(
                  saved == null ? '등록하기 >' : '편집 >',
                  style: AppText.caption.copyWith(
                    fontWeight: FontWeight.w600,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (saved == null || lines.isEmpty)
              const Text(
                '아직 등록된 취향이 없어요.\n등록해 두면 코스를 만들 때 설문 없이 바로 추천받을 수 있어요.',
                style: AppText.caption,
              )
            else
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    line,
                    style: AppText.label,
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class AuthScreen extends StatefulWidget {
  final bool isSignUp;

  /// 새로 가입하면 '취향 등록' 안내 화면을 띄울지.
  /// 일정 저장 도중의 가입처럼 하던 일을 이어가야 할 때는 false.
  final bool welcomeAfterSignUp;

  const AuthScreen({
    super.key,
    required this.isSignUp,
    this.welcomeAfterSignUp = true,
  });

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _nicknameController = TextEditingController();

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

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _nicknameController.dispose();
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

  // Google 로그인
  Future<void> _signInWithGoogle() async {
    if (_isLoading) return;

    setState(() => _isLoading = true);

    try {
      await _initializeGoogleSignIn();

      final googleUser = await GoogleSignIn.instance.authenticate();
      final googleAuth = googleUser.authentication;
      final idToken = googleAuth.idToken;

      if (idToken == null) {
        throw Exception('Google 인증 토큰을 가져오지 못했습니다.');
      }

      final credential = GoogleAuthProvider.credential(
        idToken: idToken,
      );

      final userCredential = await _signInOrLinkGuest(credential);

      final user = userCredential.user;

      if (user == null) {
        throw Exception('로그인 사용자 정보를 가져오지 못했습니다.');
      }

      final userRef =
      FirebaseFirestore.instance.collection('users').doc(user.uid);

      final userDoc = await userRef.get();

      // 신규 사용자일 때만 문서를 생성합니다.
      if (!userDoc.exists) {
        await userRef.set({
          'uid': user.uid,
          'email': user.email,
          'nickname': user.displayName ?? '사용자',
          'profileImage': user.photoURL,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }

      if (!mounted) return;

      await _finish(isNewUser: !userDoc.exists);
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;

      String message;

      switch (e.code) {
        case 'account-exists-with-different-credential':
          message = '이 이메일은 다른 로그인 방식으로 가입되어 있습니다.';
          break;
        case 'network-request-failed':
          message = '네트워크 연결을 확인해 주세요.';
          break;
        case 'operation-not-allowed':
          message = 'Firebase 콘솔에서 Google 로그인을 활성화해 주세요.';
          break;
        default:
          message = 'Google 로그인에 실패했습니다. 다시 시도해 주세요.';
      }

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
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  // 카카오 인증 및 사용자 정보 조회
  // 현재는 Firebase Authentication 로그인과 별개입니다.
  Future<void> _signInWithKakao() async {
    if (_isLoading) return;

    setState(() => _isLoading = true);

    try {
      if (await kakao.isKakaoTalkInstalled()) {
        try {
          await kakao.UserApi.instance.loginWithKakaoTalk();
        } catch (_) {
          // 카카오톡 인증이 실패하면 계정 로그인으로 다시 시도합니다.
          await kakao.UserApi.instance.loginWithKakaoAccount();
        }
      } else {
        await kakao.UserApi.instance.loginWithKakaoAccount();
      }

      final kakaoUser = await kakao.UserApi.instance.me();

      if (!mounted) return;

      final nickname =
          kakaoUser.kakaoAccount?.profile?.nickname ?? '카카오 사용자';
      final email =
          kakaoUser.kakaoAccount?.email ?? '이메일 제공 안 함';

      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
            title: const Text('카카오 인증 성공'),
            content: Text(
              '닉네임: $nickname\n'
                  '이메일: $email\n\n'
                  '현재는 카카오 인증만 완료되었습니다. '
                  'Firebase 로그인은 아직 연동되지 않았습니다.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('확인'),
              ),
            ],
          );
        },
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('카카오 로그인 실패: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  /// 로그인/가입 성공 후 화면 정리.
  /// 저장된 취향이 없으면(새 회원 포함) 이 화면을 '취향 등록' 안내로 바꾸고, 아니면 닫는다.
  Future<void> _finish({required bool isNewUser}) async {
    var showWelcome = false;

    if (widget.welcomeAfterSignUp) {
      try {
        showWelcome = await PreferenceService().shouldShowWelcome();
      } catch (e) {
        // 확인하지 못해도 로그인 자체는 끝난 것이므로 그냥 닫는다.
        debugPrint('취향 등록 안내 확인 실패: $e');
      }
    }

    if (!mounted) return;

    if (showWelcome) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => WelcomePreferencesScreen(isNewUser: isNewUser),
        ),
      );
      return;
    }

    Navigator.of(context).pop();
  }

  // 이메일 로그인 및 회원가입
  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_isLoading) return;

    setState(() => _isLoading = true);

    try {
      if (_isSignUp) {
        await _authService.signUp(
          email: _emailController.text,
          password: _passwordController.text,
          nickname: _nicknameController.text,
        );
      } else {
        await _authService.signIn(
          email: _emailController.text,
          password: _passwordController.text,
        );
      }

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isSignUp ? '회원가입이 완료되었습니다.' : '로그인되었습니다.',
          ),
        ),
      );

      await _finish(isNewUser: _isSignUp);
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
          message = '비밀번호를 6자 이상 입력해 주세요.';
          break;
        case 'user-not-found':
        case 'wrong-password':
        case 'invalid-credential':
          message = '이메일 또는 비밀번호가 올바르지 않습니다.';
          break;
        case 'network-request-failed':
          message = '네트워크 연결을 확인해 주세요.';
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
      if (mounted) {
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
                const SizedBox(height: 24),
                const Icon(
                  Icons.account_circle_outlined,
                  size: 72,
                  color: AppColors.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  _isSignUp ? 'Co:urse 회원가입' : 'Co:urse 로그인',
                  textAlign: TextAlign.center,
                  style: AppText.title1,
                ),
                const SizedBox(height: 28),

                // Google 로그인 버튼
                SizedBox(
                  height: 50,
                  child: OutlinedButton.icon(
                    onPressed: _isLoading ? null : _signInWithGoogle,
                    icon: const Icon(
                      Icons.g_mobiledata,
                      size: 30,
                      color: Colors.blue,
                    ),
                    label: const Text(
                      'Google 계정으로 계속하기',
                      style: AppText.bodyStrong,
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // 카카오 로그인 버튼
                SizedBox(
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: _isLoading ? null : _signInWithKakao,
                    icon: const Icon(
                      Icons.chat_bubble,
                      size: 21,
                      color: AppColors.textPrimary,
                    ),
                    label: const Text(
                      '카카오 계정으로 계속하기',
                      style: AppText.bodyStrong,
                    ),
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
                    '닉네임',
                    style: AppText.bodyStrong,
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _nicknameController,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      hintText: '사용할 닉네임을 입력해 주세요.',
                    ),
                    validator: (value) {
                      if (value == null || value
                          .trim()
                          .isEmpty) {
                        return '닉네임을 입력해 주세요.';
                      }
                      return null;
                    },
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
                const SizedBox(height: 8),
                TextFormField(
                  controller: _passwordController,
                  obscureText: _obscurePassword,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) {
                    if (!_isLoading) _submit();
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

                    if (_isSignUp && value.length < 6) {
                      return '비밀번호는 6자 이상이어야 합니다.';
                    }

                    return null;
                  },
                ),
                const SizedBox(height: 28),

                SizedBox(
                  height: 56,
                  child: ElevatedButton(
                    onPressed: _isLoading ? null : _submit,
                    style: ElevatedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: _isLoading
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
                  onPressed: _isLoading
                      ? null
                      : () {
                    // 같은 화면에서 전환해야 이 화면을 연 쪽(예: 일정 저장)이
                    // 로그인/회원가입이 끝날 때까지 기다릴 수 있다.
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
