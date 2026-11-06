import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_colors.dart';
import '../services/group_service.dart';
import '../widgets/primary_button.dart';
import 'group_lobby_screen.dart';
import 'group_survey_screen.dart';

/// 초대 코드로 모임에 참여. 회원가입 없이 닉네임만 입력하면 된다.
class GroupJoinScreen extends StatefulWidget {
  const GroupJoinScreen({super.key});

  @override
  State<GroupJoinScreen> createState() => _GroupJoinScreenState();
}

class _GroupJoinScreenState extends State<GroupJoinScreen> {
  final GroupService _groupService = GroupService();
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _nicknameController = TextEditingController();

  bool _joining = false;

  @override
  void initState() {
    super.initState();
    _loadNickname();
  }

  Future<void> _loadNickname() async {
    try {
      final nickname = await _groupService.savedNickname();
      if (nickname != null && mounted && _nicknameController.text.isEmpty) {
        setState(() => _nicknameController.text = nickname);
      }
    } catch (e) {
      debugPrint('닉네임 불러오기 실패: $e');
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    _nicknameController.dispose();
    super.dispose();
  }

  bool get _canJoin =>
      _codeController.text.trim().length == 6 &&
      _nicknameController.text.trim().isNotEmpty &&
      !_joining;

  Future<void> _join() async {
    FocusScope.of(context).unfocus();
    setState(() => _joining = true);

    try {
      final sessionId = await _groupService.joinByCode(
        code: _codeController.text,
        nickname: _nicknameController.text,
      );

      // 처음 참여했으면 바로 설문으로 (응답률이 가장 높은 순간),
      // 이미 응답한 모임에 다시 들어온 거면 대기실로.
      final answered = await _groupService.loadMyAnswer(sessionId) != null;

      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => answered
              ? GroupLobbyScreen(sessionId: sessionId)
              : GroupSurveyScreen(sessionId: sessionId, afterJoin: true),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _joining = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(groupErrorMessage(e))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('모임 참여'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              '초대 코드를 입력해 주세요',
              style: AppText.title1,
            ),
            const SizedBox(height: 6),
            const Text(
              '회원가입 없이 닉네임만 있으면 참여할 수 있어요',
              style: AppText.label,
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _codeController,
              maxLength: 6,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[a-zA-Z0-9]')),
                TextInputFormatter.withFunction(
                  (oldValue, newValue) =>
                      newValue.copyWith(text: newValue.text.toUpperCase()),
                ),
              ],
              onChanged: (_) => setState(() {}),
              textAlign: TextAlign.center,
              style: AppText.title1.copyWith(letterSpacing: 6),
              decoration: const InputDecoration(
                hintText: 'ABC123',
                counterText: '',
              ),
            ),
            const SizedBox(height: 20),
            const Text('닉네임', style: AppText.headline),
            const SizedBox(height: 8),
            TextField(
              controller: _nicknameController,
              maxLength: 10,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: '친구들에게 보일 이름',
                counterText: '',
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: PrimaryButton(
            label: _joining ? '참여하는 중...' : '참여하기',
            onPressed: _canJoin ? _join : null,
          ),
        ),
      ),
    );
  }
}
