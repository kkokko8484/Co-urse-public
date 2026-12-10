import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_colors.dart';
import '../models/group.dart';
import '../services/group_service.dart';
import '../services/screen_restore.dart';
import '../widgets/primary_button.dart';
import 'group_lobby_screen.dart';
import 'group_survey_screen.dart';
import 'login_required.dart';

/// 초대 코드로 모임에 참여. 회원만 참여할 수 있고, 가입할 때 적은 실명으로 보인다.
/// (전에는 가입 없이 닉네임만 적고 들어와서 누가 누군지 알기 어려웠다. docs/specs/member_signup.md)
class GroupJoinScreen extends StatefulWidget {
  /// 카카오톡 초대 카드의 "참여하기"로 열었을 때 채워 둘 초대 코드 (invite_link_service.dart).
  /// 이미 로그인한 회원이면 바로 참여한다.
  final String? initialCode;

  const GroupJoinScreen({super.key, this.initialCode});

  @override
  State<GroupJoinScreen> createState() => _GroupJoinScreenState();
}

class _GroupJoinScreenState extends State<GroupJoinScreen> with RestorableScreen<GroupJoinScreen> {
  final GroupService _groupService = GroupService();
  final TextEditingController _codeController = TextEditingController();

  bool _joining = false;

  /// 웹: 로그인하러(카카오·구글 창) 간 사이 사파리가 탭을 다시 열어도 이 화면과 초대 코드가 남게 적어 둔다
  /// (services/screen_restore.dart, 2026-12-09). 초대 링크는 앱이 시작할 때 주소창에서 지워서 다시 열면 사라졌다.
  /// 카카오톡 안 브라우저의 [브라우저로 열기]도 이 코드로 초대 링크를 다시 만든다 (InviteLinkService.reopenLink).
  @override
  String? get restoreKind => 'join';

  @override
  Map<String, dynamic>? restoreData() => {'code': _codeController.text.trim()};

  @override
  void initState() {
    super.initState();
    _codeController.text = widget.initialCode ?? '';
    // 초대 카드로 열었고 이미 로그인한 회원이면 누를 것 없이 바로 참여
    // (로그인 전이면 코드만 채워 두고, [참여하기]를 누르면 로그인 → 가입 마무리 → 참여)
    if (widget.initialCode != null && isMemberLoggedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _canJoin) _join();
      });
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  bool get _canJoin => _codeController.text.trim().length == 6 && !_joining;

  Future<void> _join() async {
    FocusScope.of(context).unfocus();

    // 모임은 회원만: 로그인(처음이면 실명·취향까지 가입)을 마치면 이어서 참여한다.
    final member = await ensureMemberLogin(
      context,
      feature: '모임 참여는',
      detail: '로그인하면 바로 이 모임에 참여할게요.',
    );
    if (!member || !mounted) return;

    setState(() => _joining = true);

    try {
      // 모임에서는 가입할 때 적은 실명으로 보인다.
      final name = await _groupService.savedNickname();
      if (name == null || name.trim().isEmpty) {
        throw Exception('내 이름을 불러오지 못했어요. 잠시 후 다시 시도해 주세요.');
      }
      final sessionId = await _groupService.joinByCode(
        code: _codeController.text,
        nickname: name,
      );

      // 처음 참여했으면 바로 설문으로 (응답률이 가장 높은 순간),
      // 이미 응답한 모임에 다시 들어온 거면 대기실로.
      // 2026-11-24 버그 점검 M16: 이미 후보를 만들거나 투표 중인 모임이면 설문을 낼 수 없어서 대기실로 보낸다
      // (전에는 설문을 내면 오류가 났다. 설문을 안 냈어도 투표는 할 수 있다)
      final session = await _groupService.loadSession(sessionId);
      final collecting = session?.status == GroupStatus.collecting;
      final answered = !collecting || await _groupService.loadMyAnswer(sessionId) != null;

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
              '친구들에게는 가입할 때 적은 실명으로 보여요',
              style: AppText.label,
            ),
            const SizedBox(height: 24),
            _CodeBoxes(
              controller: _codeController,
              autofocus: widget.initialCode == null,
              onChanged: () => setState(() {}),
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

/// 초대 코드 6칸. 한 글자씩 칸에 들어가고, 지금 입력할 칸은 주황 테두리.
/// 실제 입력은 칸 위에 투명하게 덮은 입력창 하나가 받는다 (붙여넣기·지우기도 그대로 된다).
class _CodeBoxes extends StatefulWidget {
  static const int length = 6;

  final TextEditingController controller;
  final bool autofocus;
  final VoidCallback onChanged;

  const _CodeBoxes({
    required this.controller,
    required this.autofocus,
    required this.onChanged,
  });

  @override
  State<_CodeBoxes> createState() => _CodeBoxesState();
}

class _CodeBoxesState extends State<_CodeBoxes> {
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final code = widget.controller.text;
    // 다 채웠으면 마지막 칸을 가리킨다.
    final active = _focus.hasFocus ? code.length.clamp(0, _CodeBoxes.length - 1) : -1;

    return SizedBox(
      height: 56,
      child: Stack(
        children: [
          Row(
            children: [
              for (var i = 0; i < _CodeBoxes.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: i == active ? Colors.white : AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      border: Border.all(
                        color: i == active ? AppColors.primary : Colors.transparent,
                        width: 1.5,
                      ),
                    ),
                    child: i < code.length
                        ? Text(code[i], style: AppText.title2)
                        : (i == active
                            ? Container(width: 2, height: 22, color: AppColors.primary)
                            : null),
                  ),
                ),
              ],
            ],
          ),
          // 칸 위를 덮는 투명한 입력창: 어디를 눌러도 키보드가 뜬다.
          Positioned.fill(
            child: TextField(
              controller: widget.controller,
              focusNode: _focus,
              autofocus: widget.autofocus,
              maxLength: _CodeBoxes.length,
              showCursor: false,
              enableInteractiveSelection: false,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.visiblePassword, // 영문·숫자 키보드, 자동완성 없음
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[a-zA-Z0-9]')),
                TextInputFormatter.withFunction(
                  (oldValue, newValue) => newValue.copyWith(text: newValue.text.toUpperCase()),
                ),
              ],
              onChanged: (_) {
                setState(() {});
                widget.onChanged();
              },
              style: const TextStyle(color: Colors.transparent, fontSize: 1),
              decoration: const InputDecoration(
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                counterText: '',
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
