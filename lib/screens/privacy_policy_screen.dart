import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../data/privacy_policy.dart';
import '../services/consent_service.dart';

/// 개인정보 처리방침 (2026-12-08 보안 점검). 동의 화면·마이페이지에서 연다. 웹은 /privacy.html.
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('개인정보 처리방침')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            const Text(PrivacyPolicy.title, style: AppText.title2),
            const SizedBox(height: 4),
            const Text('시행일 ${ConsentService.effectiveDate}', style: AppText.caption),
            for (final section in PrivacyPolicy.sections) ...[
              const SizedBox(height: 22),
              Text(section.title, style: AppText.headline),
              const SizedBox(height: 8),
              for (final line in section.lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 1),
                        child: Text('•  ', style: AppText.body),
                      ),
                      Expanded(child: Text(line, style: AppText.body)),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
