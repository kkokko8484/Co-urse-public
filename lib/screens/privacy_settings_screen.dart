import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../services/consent_service.dart';
import 'privacy_policy_screen.dart';

/// 마이페이지 > 개인정보 (2026-12-08 보안 점검): 동의한 날·처리방침 보기·건강 정보 동의 켜고 끄기.
/// 건강 정보 동의를 거두면 저장된 못 먹는 음식·알레르기와 모임 응답의 그 값을 지운다.
class PrivacySettingsScreen extends StatefulWidget {
  const PrivacySettingsScreen({super.key});

  @override
  State<PrivacySettingsScreen> createState() => _PrivacySettingsScreenState();
}

class _PrivacySettingsScreenState extends State<PrivacySettingsScreen> {
  ConsentStatus? _status;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final status = await ConsentService().load(fresh: true);
      if (mounted) setState(() => _status = status);
    } catch (e) {
      debugPrint('동의 불러오기 실패: $e');
      if (mounted) setState(() => _status = ConsentStatus.none);
    }
  }

  Future<void> _setHealth(bool value) async {
    if (_saving) return;
    if (!value) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('건강 정보 동의를 거둘까요?'),
          content: const Text('저장된 못 먹는 음식·알레르기와 모임 설문의 그 답을 지워요.\n코스에서 그 음식을 빼 드리지 못하게 돼요.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('그대로 두기')),
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('거두고 지우기')),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _saving = true);
    try {
      final status = await ConsentService().setHealth(value).timeout(const Duration(seconds: 20));
      if (!mounted) return;
      setState(() {
        _status = status;
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(value ? '건강 정보 수집에 동의했어요.' : '건강 정보 동의를 거두고 저장된 정보를 지웠어요.')),
      );
    } catch (e) {
      debugPrint('건강 정보 동의 바꾸기 실패: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('바꾸지 못했어요. 인터넷 연결을 확인하고 다시 해 주세요.')),
      );
    }
  }

  String _date(DateTime? d) => d == null ? '-' : '${d.year}.${d.month}.${d.day}';

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('개인정보')),
      body: status == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('개인정보 수집·이용 (필수)', style: AppText.bodyStrong),
                  subtitle: Text('동의한 날 ${_date(status.agreedAt)}', style: AppText.caption),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: status.health,
                  activeThumbColor: AppColors.primary,
                  onChanged: _saving ? null : _setHealth,
                  title: const Text('건강 정보 수집·이용 (선택)', style: AppText.bodyStrong),
                  subtitle: const Text('못 먹는 음식·알레르기. 끄면 저장된 정보를 지워요.', style: AppText.caption),
                ),
                const Divider(height: 24, color: AppColors.divider),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('개인정보 처리방침', style: AppText.body),
                  trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const PrivacyPolicyScreen()),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  '모든 정보를 지우려면 마이페이지 > 프로필 > 회원 탈퇴를 눌러 주세요.',
                  style: AppText.caption,
                ),
              ],
            ),
    );
  }
}
