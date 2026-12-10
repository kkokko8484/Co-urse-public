import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../services/auth_service.dart';
import '../services/member_profile.dart';

/// 마이페이지 > 개인정보 수정: 이름(실명) 변경 / 비밀번호 변경 / 회원 탈퇴
class ProfileEditScreen extends StatefulWidget {
  const ProfileEditScreen({super.key});

  @override
  State<ProfileEditScreen> createState() => _ProfileEditScreenState();
}

class _ProfileEditScreenState extends State<ProfileEditScreen> {
  final AuthService _authService = AuthService();
  final _nameController = TextEditingController();

  bool _loadingName = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadName();
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _loadName() async {
    final user = _authService.currentUser;
    if (user == null) return;

    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      _nameController.text = displayNameOf(doc.data()) ?? user.displayName ?? '';
    } catch (e) {
      _nameController.text = user.displayName ?? '';
    }

    if (mounted) setState(() => _loadingName = false);
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  String _authErrorMessage(Object e) {
    if (e is FirebaseAuthException) {
      switch (e.code) {
        case 'wrong-password':
        case 'invalid-credential':
          return '현재 비밀번호가 올바르지 않습니다.';
        case 'weak-password':
          return '새 비밀번호는 6자 이상이어야 합니다.';
        case 'requires-recent-login':
          return '보안을 위해 로그아웃 후 다시 로그인한 뒤 시도해 주세요.';
        case 'too-many-requests':
          return '시도가 너무 많아요. 잠시 후 다시 시도해 주세요.';
      }
    }
    // 그 밖의 오류는 원문(영어)을 보여 주지 않고 로그로만 남긴다.
    debugPrint('개인정보 수정 실패: $e');
    return '바꾸지 못했어요. 잠시 후 다시 시도해 주세요.';
  }

  /// 이름은 실명만 받는다 (가입할 때와 같은 확인, member_profile.dart)
  Future<void> _saveName() async {
    final problem = validateRealName(_nameController.text);
    if (problem != null) {
      _showMessage(problem);
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      await _authService.updateName(_nameController.text);
      if (!mounted) return;
      _nameController.text = normalizeRealName(_nameController.text);
      _showMessage('이름을 변경했어요.');
    } catch (e) {
      if (!mounted) return;
      _showMessage('이름을 변경하지 못했어요.\n${_authErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePassword() async {
    final current = TextEditingController();
    final next = TextEditingController();
    final confirm = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('비밀번호 변경'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: current,
                obscureText: true,
                decoration: const InputDecoration(labelText: '현재 비밀번호'),
                validator: (v) =>
                    (v == null || v.isEmpty) ? '현재 비밀번호를 입력해 주세요.' : null,
              ),
              TextFormField(
                controller: next,
                obscureText: true,
                decoration: const InputDecoration(labelText: '새 비밀번호 (6자 이상)'),
                validator: (v) =>
                    (v == null || v.length < 6) ? '6자 이상 입력해 주세요.' : null,
              ),
              TextFormField(
                controller: confirm,
                obscureText: true,
                decoration: const InputDecoration(labelText: '새 비밀번호 확인'),
                validator: (v) =>
                    v != next.text ? '새 비밀번호가 일치하지 않습니다.' : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.of(dialogContext).pop(true);
              }
            },
            child: const Text('변경'),
          ),
        ],
      ),
    );

    final currentPassword = current.text;
    final newPassword = next.text;
    current.dispose();
    next.dispose();
    confirm.dispose();

    if (ok != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await _authService.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      if (!mounted) return;
      _showMessage('비밀번호를 변경했어요.');
    } catch (e) {
      if (!mounted) return;
      _showMessage('비밀번호를 변경하지 못했어요.\n${_authErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteAccount() async {
    final usesPassword = _authService.usesPassword;
    final passwordController = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('회원 탈퇴'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '저장한 일정, 코스, 내 취향이 모두 삭제되고 되돌릴 수 없어요.\n정말 탈퇴할까요?',
            ),
            if (usesPassword)
              TextField(
                controller: passwordController,
                obscureText: true,
                decoration: const InputDecoration(labelText: '비밀번호 확인'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('탈퇴하기'),
          ),
        ],
      ),
    );

    final password = passwordController.text;
    passwordController.dispose();

    if (ok != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await _authService.deleteAccount(password: password);
      if (!mounted) return;
      _showMessage('탈퇴가 완료되었어요. 이용해 주셔서 감사합니다.');
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      _showMessage('탈퇴하지 못했어요.\n${_authErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = _authService.currentUser;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18, color: AppColors.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('개인정보 수정'),
      ),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text('이메일', style: AppText.caption),
            const SizedBox(height: 6),
            Text(
              user?.email ?? '-',
              style: AppText.bodyStrong,
            ),
            const SizedBox(height: 24),
            const Text('이름 (실명)', style: AppText.caption),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _nameController,
                    enabled: !_loadingName,
                    maxLength: realNameMaxLength,
                    decoration: const InputDecoration(
                      hintText: '실명을 입력해 주세요',
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                ElevatedButton(
                  onPressed: _loadingName ? null : _saveName,
                  child: const Text('저장'),
                ),
              ],
            ),
            const SizedBox(height: 24),
            const Divider(),
            if (_authService.usesPassword)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.lock_outline, color: AppColors.textSecondary),
                title: const Text('비밀번호 변경', style: AppText.body),
                trailing: const Icon(Icons.chevron_right, color: AppColors.textTertiary),
                onTap: _changePassword,
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.person_remove_outlined, color: AppColors.danger),
              title: Text('회원 탈퇴', style: AppText.body.copyWith(color: AppColors.danger)),
              onTap: _deleteAccount,
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 24),
                child: Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }
}
