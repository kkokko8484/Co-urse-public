import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../data/privacy_policy.dart';
import '../services/consent_service.dart';
import '../widgets/primary_button.dart';
import 'privacy_policy_screen.dart';

/// 개인정보 동의 화면 (2026-12-08 보안 점검, 피드백 "가입 시 개인정보 활용 동의").
/// 가입 마무리의 첫 단계, 예전 회원의 다음 로그인, 모임 게스트의 설문 전에 띄운다.
/// 필수 동의를 해야 [다음]이 켜진다. 저장하면 true로 닫힌다 (뒤로 가면 null — 부르는 쪽이 그만두기로 처리).
class ConsentScreen extends StatefulWidget {
  /// 모임 게스트(로그인 없이 초대로 들어온 사람)면 문구를 조금 바꾼다
  final bool guest;

  /// 예전에 동의한 적이 있는데 문구가 바뀌어 다시 받는 경우
  final bool renewal;

  const ConsentScreen({super.key, this.guest = false, this.renewal = false});

  /// 띄우고 결과를 기다린다. 동의를 저장하면 true.
  static Future<bool> open(BuildContext context, {bool guest = false, bool renewal = false}) async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => ConsentScreen(guest: guest, renewal: renewal)),
    );
    return done == true;
  }

  @override
  State<ConsentScreen> createState() => _ConsentScreenState();
}

class _ConsentScreenState extends State<ConsentScreen> {
  bool _required = false;
  bool _health = false;
  bool _saving = false;

  bool get _all => _required && _health;

  Future<void> _save() async {
    if (!_required || _saving) return;
    setState(() => _saving = true);
    try {
      await ConsentService().save(health: _health).timeout(const Duration(seconds: 15));
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('동의 저장 실패: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('저장하지 못했어요. 인터넷 연결을 확인하고 다시 눌러 주세요.')),
      );
    }
  }

  void _openPolicy() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PrivacyPolicyScreen()));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('개인정보 동의')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            Text(
              widget.renewal ? '개인정보 처리방침이 바뀌었어요' : '정보를 이렇게 써요',
              style: AppText.title1,
            ),
            const SizedBox(height: 6),
            Text(
              widget.guest
                  ? '모임 설문에 답하기 전에 확인해 주세요.\n동의한 내용은 언제든 바꿀 수 있어요.'
                  : '코스를 추천하고 친구와 모임을 하려면 동의가 필요해요.\n동의한 내용은 언제든 바꿀 수 있어요.',
              style: AppText.label,
            ),
            const SizedBox(height: 24),
            _CheckRow(
              value: _all,
              title: '모두 동의',
              strong: true,
              onChanged: (v) => setState(() {
                _required = v;
                _health = v;
              }),
            ),
            const Divider(height: 24, color: AppColors.divider),
            _CheckRow(
              value: _required,
              title: '[필수] 개인정보 수집·이용',
              detail: PrivacyPolicy.requiredSummary,
              onChanged: (v) => setState(() => _required = v),
            ),
            const SizedBox(height: 14),
            _CheckRow(
              value: _health,
              title: '[선택] 건강 정보(못 먹는 음식·알레르기) 수집·이용',
              detail: PrivacyPolicy.healthSummary,
              onChanged: (v) => setState(() => _health = v),
            ),
            const SizedBox(height: 18),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _openPolicy,
                child: const Text('개인정보 처리방침 전체 보기'),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: PrimaryButton(
            label: _saving ? '저장하는 중...' : (_required ? '동의하고 계속하기' : '필수 항목에 동의해 주세요'),
            onPressed: _required && !_saving ? _save : null,
          ),
        ),
      ),
    );
  }
}

class _CheckRow extends StatelessWidget {
  final bool value;
  final String title;
  final String? detail;
  final bool strong;
  final ValueChanged<bool> onChanged;

  const _CheckRow({
    required this.value,
    required this.title,
    required this.onChanged,
    this.detail,
    this.strong = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            value: value,
            onChanged: (v) => onChanged(v ?? false),
            activeColor: AppColors.primary,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: strong ? AppText.title3 : AppText.bodyStrong),
                  if (detail != null) ...[
                    const SizedBox(height: 4),
                    Text(detail!, style: AppText.caption),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
