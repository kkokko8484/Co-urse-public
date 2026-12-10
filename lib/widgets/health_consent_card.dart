import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../services/consent_service.dart';

/// 건강 정보(못 먹는 음식·알레르기)에 동의하지 않은 사람에게 그 질문 대신 보이는 카드 (2026-12-08 보안 점검).
/// [동의하고 입력하기]를 누르면 동의를 저장하고 [onAgreed]를 부른다 (부르는 쪽이 질문을 보여 준다).
class HealthConsentCard extends StatefulWidget {
  final VoidCallback onAgreed;

  const HealthConsentCard({super.key, required this.onAgreed});

  @override
  State<HealthConsentCard> createState() => _HealthConsentCardState();
}

class _HealthConsentCardState extends State<HealthConsentCard> {
  bool _saving = false;

  Future<void> _agree() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await ConsentService().setHealth(true).timeout(const Duration(seconds: 15));
      if (!mounted) return;
      widget.onAgreed();
    } catch (e) {
      debugPrint('건강 정보 동의 저장 실패: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('저장하지 못했어요. 인터넷 연결을 확인하고 다시 눌러 주세요.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('못 먹는 음식·알레르기는 건강 정보라 따로 동의를 받아요', style: AppText.bodyStrong),
          const SizedBox(height: 4),
          const Text(
            '동의하면 그 음식이 주메뉴인 가게를 코스에서 빼 드려요. 동의하지 않아도 코스는 만들 수 있어요.',
            style: AppText.caption,
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: _saving ? null : _agree,
            child: Text(_saving ? '저장하는 중...' : '동의하고 입력하기'),
          ),
        ],
      ),
    );
  }
}
