import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'mypage_screen.dart';

/// 회원 로그인 상태인지 (모임 참여용 게스트(익명) 계정은 회원이 아니다)
bool get isMemberLoggedIn {
  final user = FirebaseAuth.instance.currentUser;
  return user != null && !user.isAnonymous;
}

/// 회원 전용 기능 앞에서 호출: 이미 회원이면 바로 true.
/// 아니면 "○○은 로그인 후 사용할 수 있어요" 팝업 → 로그인/회원가입 화면.
/// 로그인에 성공하면 true를 돌려주므로 호출한 쪽은 하던 일을 그대로 이어가면 된다.
Future<bool> ensureMemberLogin(
  BuildContext context, {
  required String feature,
  String? detail,
}) async {
  if (isMemberLoggedIn) return true;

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

  await Navigator.of(context).push(
    MaterialPageRoute(
      // 가입 후 취향 등록 안내 없이 바로 돌아와서 하던 일을 이어간다.
      builder: (_) => const AuthScreen(
        isSignUp: false,
        welcomeAfterSignUp: false,
      ),
    ),
  );

  return isMemberLoggedIn;
}
