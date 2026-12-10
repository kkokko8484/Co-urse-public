import 'package:flutter/material.dart';

import '../app_colors.dart';

/// 대기실 초대 상자 (2026-12-09 A안): '초대 코드' 작은 글자와 코드를 가운데에 크게,
/// 그 아래 한 줄에 같은 크기 알약 버튼 [복사] [카카오톡] [문자]를 가운데 정렬로 놓는다.
/// (12/08 B안은 '초대 코드 57YT7H [복사]' 한 줄 + 넓은 [카카오톡으로 초대하기] + 글자 버튼 [문자로 보내기]였다)
class InviteCodeCard extends StatelessWidget {
  final String code;
  final VoidCallback onKakao;
  final VoidCallback onSms;
  final VoidCallback onCopy;

  const InviteCodeCard({
    super.key,
    required this.code,
    required this.onKakao,
    required this.onSms,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
      decoration: BoxDecoration(
        color: AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('초대 코드', style: AppText.caption, textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Semantics(
            label: '초대 코드 ${code.split('').join(' ')}',
            excludeSemantics: true,
            child: Text(
              code,
              textAlign: TextAlign.center,
              style: AppText.title1.copyWith(letterSpacing: 6, color: AppColors.primary),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _PillButton(
                  icon: Icons.copy_rounded,
                  label: '복사',
                  semanticLabel: '초대 코드 복사',
                  onPressed: onCopy,
                ),
              ),
              const SizedBox(width: 8),
              // 카카오톡으로 바로 열어 친구·단톡방에 초대 메시지를 보낸다 (카카오톡이 없으면 공유 창).
              Expanded(
                child: _PillButton(
                  icon: Icons.chat_bubble_rounded,
                  label: '카카오톡',
                  semanticLabel: '카카오톡으로 초대하기',
                  onPressed: onKakao,
                  // 카카오 브랜드 색 (카카오 로그인 버튼과 같은 색)
                  background: const Color(0xFFFEE500),
                  foreground: const Color(0xFF191919),
                  outlined: false,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _PillButton(
                  icon: Icons.sms_outlined,
                  label: '문자',
                  semanticLabel: '문자로 보내기',
                  onPressed: onSms,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 같은 크기 알약 버튼 (아이콘 + 짧은 글자)
class _PillButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback onPressed;
  final Color background;
  final Color foreground;
  final bool outlined;

  const _PillButton({
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onPressed,
    this.background = AppColors.background,
    this.foreground = AppColors.textPrimary,
    this.outlined = true,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: foreground,
          backgroundColor: background,
          side: outlined ? const BorderSide(color: AppColors.divider) : BorderSide.none,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size(0, 42),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        // 글자 스타일은 Text에 준다. (버튼 textStyle로 주면 테마 글꼴이 빠진다)
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.body.copyWith(fontSize: 13, color: foreground, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
