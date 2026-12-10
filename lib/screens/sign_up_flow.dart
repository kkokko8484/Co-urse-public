import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/consent_service.dart';
import '../services/member_profile.dart';
import '../widgets/primary_button.dart';
import '../widgets/step_scaffold.dart';
import 'consent_screen.dart';
import 'preference_screen.dart';
import 'privacy_policy_screen.dart';

/// 가입 마무리 (docs/specs/member_signup.md): 개인정보 동의 → 안내 팝업 → 실명(없을 때) → 취향 → 피하고 싶은 것.
/// 2026-12-08 보안 점검: 지금 문구로 동의하지 않은 계정(새 가입·예전 회원)은 동의부터 받는다. 안 하면 로그아웃.
/// 동의한 지 1년이 지나면 한 번 다시 알린다 ([showConsentNotice]).
/// 회원은 실명과 내 취향까지 정해야 가입이 끝난다 (이메일·구글·카카오 모두, 예전에 가입한 계정도).
/// 2026-12-03: 예전 설문(분위기 등)으로 고른 취향만 있는 계정도 새 설문으로 한 번 다시 고른다 (전에 고른 답은 채워 둔다).
/// - 이미 다 했으면 아무것도 띄우지 않고 true.
/// - 다 저장하면 true. 도중에 그만두면 로그아웃하고 false (반쯤 가입한 계정으로 회원 기능을 쓰지 않게).
/// - 회원 정보를 못 읽으면(인터넷 끊김 등) 막지 않고 true. 다음에 회원 기능을 쓸 때 다시 확인한다.
/// 이미 띄운 흐름이 있으면 새로 띄우지 않고 그 결과를 같이 기다린다.
Future<bool> completeSignUp(BuildContext context) =>
    _running ??= _completeSignUp(context).whenComplete(() => _running = null);

Future<bool>? _running;

Future<bool> _completeSignUp(BuildContext context) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null || user.isAnonymous) return false;

  final service = MemberProfileService();
  if (service.isKnownComplete(user.uid)) return true;

  final MemberProfileStatus status;
  try {
    status = await service.load().timeout(const Duration(seconds: 10));
  } catch (e) {
    debugPrint('가입 상태 확인 실패, 이번에는 넘어감: $e');
    return true;
  }
  if (status.isComplete) {
    service.markComplete(user.uid);
    if (status.consent.noticeDue(DateTime.now()) && context.mounted) {
      await showConsentNotice(context, status.consent);
    }
    return true;
  }
  if (!context.mounted) return false;

  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);

  if (status.needsConsent) {
    final agreed = await ConsentScreen.open(context, renewal: status.consent.version > 0);
    if (!agreed) {
      try {
        await AuthService().signOut();
      } catch (e) {
        debugPrint('동의 안 함: 로그아웃 실패 $e');
      }
      ConsentService.forget();
      messenger.showSnackBar(
        const SnackBar(content: Text('개인정보 수집·이용에 동의해야 회원 기능을 쓸 수 있어요. 로그아웃했어요.')),
      );
      return false;
    }
    if (!status.needsPreferences && status.hasName) {
      service.markComplete(user.uid);
      return true;
    }
    if (!navigator.mounted) return false;
  }
  final stepTotal = (status.hasName ? 0 : 1) + (status.needsPreferences ? 2 : 0);
  // 예전 설문으로 고른 취향이 있는 계정: 새 설문으로 다시 고른다 (고른 적 있는 답은 채워 둔다)
  final retake = status.preferencesOutdated;

  // 아무 말 없이 취향(이름) 화면이 뜨면 당황스러워서, 무엇을 하면 가입이 끝나는지 팝업으로 먼저 알린다.
  await showSignUpGuide(
    context,
    needsName: !status.hasName,
    needsPreferences: status.needsPreferences,
    retake: retake,
  );
  if (!navigator.mounted) return false;

  final done = await navigator.push<bool>(
    MaterialPageRoute(
      builder: (_) => SignUpQuitGuard(
        retake: retake,
        child: status.hasName
            // 이름은 있고 취향만 없으면 바로 취향부터 (이메일 가입은 가입 화면에서 이름을 받았다)
            ? PreferenceScreen(
                data: signUpFlowData(status),
                stepIndex: 1,
                stepTotal: stepTotal,
                editingProfile: true,
                signUp: !retake,
                retake: retake,
              )
            : SignUpNameScreen(
                stepTotal: stepTotal,
                needsPreferences: status.needsPreferences,
                status: status,
              ),
      ),
    ),
  );

  if (done == true) {
    service.markComplete(user.uid);
    return true;
  }

  // 그만뒀으면 로그아웃한다. 다시 로그인하면 남은 단계부터 이어서 한다.
  try {
    await AuthService().signOut();
  } catch (e) {
    debugPrint('가입 그만둠: 로그아웃 실패 $e');
  }
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        retake
            ? '취향을 다시 고르지 않아 로그아웃했어요. 다시 로그인하면 이어서 할 수 있어요.'
            : '가입을 마치지 않아 로그아웃했어요. 다시 로그인하면 이어서 할 수 있어요.',
      ),
    ),
  );
  return false;
}

/// 가입 마무리 취향 단계에 넘길 값: 새 가입은 빈 설문, 예전 설문으로 고른 취향이 있으면 그 답을 새 설문 모양으로 옮겨 채운다
/// (활동 '게임·오락' → '놀이', 예산 '~1만원' → '1~2만원' 등은 UserPreferences.fromMap이 옮긴다. 예전 '분위기'는 버린다)
CourseFlowData signUpFlowData(MemberProfileStatus status) {
  final data = CourseFlowData(mode: FlowMode.solo);
  final saved = status.preferences;
  if (status.preferencesOutdated && saved != null) data.applyPreferences(saved);
  return data;
}

/// 가입 마무리 전에 띄우는 안내 팝업 (2026-12-03 시안 1번: 아이콘 + 큰 버튼).
/// 회원가입을 누르자마자 아무 안내 없이 취향 화면이 나와서, 가입이 끝나려면 무엇을 해야 하는지 먼저 알린다.
/// 버튼을 눌러야만 닫힌다 (바깥을 누르거나 폰 뒤로 버튼으로는 안 닫힌다). 그만두기는 다음 화면에서 뒤로.
Future<void> showSignUpGuide(
  BuildContext context, {
  required bool needsName,
  required bool needsPreferences,
  bool retake = false,
}) {
  final (icon, title, message, action) = switch ((needsName, needsPreferences)) {
    // 예전에 가입한 계정: 취향 설문이 바뀌어서 한 번 다시 고른다 (2026-12-03, 실명도 없으면 이름부터)
    (_, true) when retake => (
        Icons.tune_rounded,
        needsName ? '이름과 새 취향을 알려 주세요' : '취향을 다시 골라 주세요',
        '취향 설문이 더 자세해졌어요.\n자리 조건과 하고 싶은 활동까지\n한 번만 다시 골라 주세요.',
        needsName ? '시작하기' : '취향 다시 고르기',
      ),
    // 구글·카카오 첫 로그인 (이름 → 취향)
    (true, true) => (
        Icons.favorite_border_rounded,
        '이름과 취향을 알려 주세요',
        '가입 마지막 단계예요.\n실명을 적고 취향을 고르면\n딱 맞는 코스를 추천해 드려요.',
        '시작하기',
      ),
    // 취향은 있고 실명만 없는 예전 계정
    (true, false) => (
        Icons.person_outline_rounded,
        '실명을 알려 주세요',
        '모임에서 친구들이 알아볼 수 있게\n실명으로 가입해 주세요.',
        '이름 적으러 가기',
      ),
    // 이메일 가입 직후 (이름은 가입 화면에서 받았다)
    _ => (
        Icons.favorite_border_rounded,
        '취향을 알려 주세요',
        // 2026-12-03 설문에서 '분위기'를 뺐다 (칸별 자리 조건은 안 골라도 된다)
        '가입 마지막 단계예요.\n좋아하는 음식·활동을 고르면\n딱 맞는 코스를 추천해 드려요.',
        '취향 고르러 가기',
      ),
  };

  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => PopScope(
      canPop: false,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 32),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: const BoxDecoration(
                  color: AppColors.primarySoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 28, color: AppColors.primary),
              ),
              const SizedBox(height: 16),
              Text(title, textAlign: TextAlign.center, style: AppText.title3),
              const SizedBox(height: 8),
              Text(message, textAlign: TextAlign.center, style: AppText.label),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: Text(action),
                ),
              ),
              const SizedBox(height: 10),
              Text(retake ? '전에 고른 답은 채워 뒀어요' : '1분이면 끝나요', style: AppText.small),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 가입 마무리의 첫 화면을 감싼다: 뒤로(앱바·폰 뒤로 버튼)를 누르면 그만둘지 묻고, 그만두면 false로 닫는다.
/// 마지막 단계를 마친 화면이 Navigator.pop(true)로 닫는 것은 막지 않는다.
class SignUpQuitGuard extends StatelessWidget {
  final Widget child;

  /// 예전에 가입한 계정이 새 설문으로 취향을 다시 고르는 중 (묻는 말만 다르다)
  final bool retake;

  const SignUpQuitGuard({super.key, required this.child, this.retake = false});

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final quit = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(retake ? '취향 다시 고르기를 그만둘까요?' : '가입을 그만둘까요?'),
            content: Text(
              retake
                  ? '새 설문으로 취향을 골라야 코스를 만들 수 있어요.\n지금 나가면 로그아웃돼요.'
                  : '이름과 취향까지 정해야 가입이 끝나요.\n지금 나가면 로그아웃돼요.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('계속하기'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('그만두기'),
              ),
            ],
          ),
        );
        if (quit == true && context.mounted) Navigator.of(context).pop(false);
      },
      child: child,
    );
  }
}

/// 가입 마무리 1단계: 실명. 구글·카카오로 처음 로그인했거나, 실명 없이 가입한 예전 계정일 때.
/// 저장하면 취향 단계로 이어지고, 취향까지 마치면 true로 닫힌다.
class SignUpNameScreen extends StatefulWidget {
  final int stepTotal;

  /// 이름 다음에 취향도 받아야 하는지 (취향이 이미 있으면 이름만 받고 끝)
  final bool needsPreferences;

  /// 가입 상태 (예전 설문으로 고른 취향이 있으면 취향 단계에 그 답을 채운다). 없으면 새 가입처럼
  final MemberProfileStatus? status;

  const SignUpNameScreen({
    super.key,
    required this.stepTotal,
    required this.needsPreferences,
    this.status,
  });

  @override
  State<SignUpNameScreen> createState() => _SignUpNameScreenState();
}

class _SignUpNameScreenState extends State<SignUpNameScreen> {
  final TextEditingController _controller = TextEditingController();

  /// '다음'을 눌렀을 때 찾은 문제. 고치기 시작하면 지운다.
  /// (한글은 'ㄱ → 기 → 김'처럼 조합되므로 입력하는 동안에는 검사하지 않는다)
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    if (_saving) return;
    final problem = validateRealName(_controller.text);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      // 와이파이가 끊기면 저장이 끝나지 않으므로 시간을 정해 두고 안내한다 (avoid_screen.dart와 같이)
      await AuthService().updateName(_controller.text).timeout(const Duration(seconds: 15));
    } catch (e) {
      debugPrint('실명 저장 실패: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e is TimeoutException
                ? '인터넷 연결을 확인하고 다시 눌러 주세요.'
                : '이름을 저장하지 못했어요. 잠시 후 다시 시도해 주세요.',
          ),
        ),
      );
      return;
    }
    if (!mounted) return;
    setState(() => _saving = false);

    if (!widget.needsPreferences) {
      Navigator.of(context).pop(true);
      return;
    }

    final status = widget.status;
    final retake = status?.preferencesOutdated ?? false;
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PreferenceScreen(
          data: status == null ? CourseFlowData(mode: FlowMode.solo) : signUpFlowData(status),
          stepIndex: 2,
          stepTotal: widget.stepTotal,
          editingProfile: true,
          signUp: !retake,
          retake: retake,
        ),
      ),
    );
    // 취향 단계에서 뒤로 왔으면 이름 화면에 그대로 둔다.
    if (done == true && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return StepScaffold(
      title: '회원가입',
      stepIndex: 1,
      stepTotal: widget.stepTotal,
      showClose: false,
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),
            const Text('이름을 알려 주세요', style: AppText.title1),
            const SizedBox(height: 6),
            const Text(
              '모임에서 친구들이 누구인지 알아볼 수 있게\n실명으로 적어 주세요.',
              style: AppText.label,
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _controller,
              autofocus: true,
              maxLength: realNameMaxLength,
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _next(),
              decoration: InputDecoration(
                hintText: '예: 홍길동',
                counterText: '',
                errorText: _error,
              ),
            ),
          ],
        ),
      ),
      bottomButton: PrimaryButton(
        label: _saving ? '저장하는 중...' : '다음',
        onPressed: _saving || _controller.text.trim().isEmpty ? null : _next,
      ),
    );
  }
}

/// 주기 고지 (2026-12-08 보안 점검, 피드백 "주기적으로 고지"): 동의한 지 1년이 지나면 한 번 알린다.
/// 확인을 누르면 알린 날을 적고, 처리방침을 열어 볼 수 있다.
Future<void> showConsentNotice(BuildContext context, ConsentStatus consent) async {
  final open = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('개인정보 이용 안내'),
      content: Text(
        '동의하신 대로 이름·취향·코스와 일정·모임 응답을 코스 추천과 모임 진행에 쓰고 있어요.'
        '${consent.health ? '\n못 먹는 음식·알레르기 정보도 코스에서 그 음식을 빼는 데 쓰고 있어요.' : ''}'
        '\n\n마이페이지 > 개인정보에서 언제든 바꾸거나 탈퇴할 수 있어요.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('처리방침 보기')),
        TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('확인')),
      ],
    ),
  );
  try {
    await ConsentService().markNoticed();
  } catch (e) {
    debugPrint('고지 기록 실패: $e');
  }
  if (open == true && context.mounted) {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PrivacyPolicyScreen()));
  }
}
