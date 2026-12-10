import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'mypage_screen.dart';
import 'sign_up_flow.dart';

/// 회원 로그인 상태인지 (모임 참여용 게스트(익명) 계정은 회원이 아니다)
bool get isMemberLoggedIn {
  final user = FirebaseAuth.instance.currentUser;
  return user != null && !user.isAnonymous;
}

/// 회원 전용 기능 앞에서 호출 (docs/specs/member_signup.md).
/// 로그인하지 않았으면 홈·탐색 둘러보기만 되고, 코스 만들기·모임·일정 등록은 회원만 쓸 수 있다.
/// - 가입을 마친 회원(실명·취향)이면 바로 true.
/// - 로그인은 했지만 가입을 마치지 않았으면 가입 마무리(이름 → 취향)를 띄운다.
/// - 로그인 전이면 "○○은 로그인 후 사용할 수 있어요" 팝업 → 로그인/회원가입 화면 (가입 마무리까지).
/// 가입까지 마치면 true를 돌려주므로 호출한 쪽은 하던 일을 그대로 이어가면 된다.
Future<bool> ensureMemberLogin(
  BuildContext context, {
  required String feature,
  String? detail,
}) async {
  if (isMemberLoggedIn) return completeSignUp(context);

  final goLogin = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('로그인이 필요해요'),
      content: Text(
        '$feature 로그인 후 사용할 수 있어요.'
        '${detail == null ? '' : '\n$detail'}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('취소'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('로그인하기'),
        ),
      ],
    ),
  );

  if (goLogin != true || !context.mounted) return false;

  // 로그인 화면은 가입 마무리(실명·취향)까지 마쳐야 true로 닫힌다.
  final done = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => const AuthScreen(isSignUp: false),
    ),
  );

  return done == true && isMemberLoggedIn;
}
