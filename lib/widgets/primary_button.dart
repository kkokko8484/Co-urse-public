import 'package:flutter/material.dart';
import '../app_colors.dart';

/// 화면 하단 큰 버튼 (토스처럼 꽉 찬 둥근 버튼, 누르면 살짝 작아진다)
/// - 기본: 주황 채움 (화면의 주 행동, 한 화면에 하나)
/// - [outlined]: 흰 바탕 + 얇은 회색 테두리 보조 버튼 (예: '다시 추천')
/// - [success]: 예전 초록 버튼 자리. 지금은 기본과 같은 주황 (버튼 색을 하나로 통일)
class PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool outlined;
  final bool success;

  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.outlined = false,
    this.success = false,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final Color background = !enabled
        ? AppColors.surface
        : outlined
            ? AppColors.background
            : AppColors.primary;
    final Color foreground = !enabled
        ? AppColors.textTertiary
        : outlined
            ? AppColors.textPrimary
            : Colors.white;

    return PressScale(
      enabled: enabled,
      child: SizedBox(
        width: double.infinity,
        height: 56,
        child: Material(
          color: background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: outlined && enabled ? const BorderSide(color: AppColors.divider) : BorderSide.none,
          ),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(16),
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  color: foreground,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 누르는 동안 살짝 작아지는 효과 (버튼·카드에 감싸서 쓴다)
class PressScale extends StatefulWidget {
  final Widget child;
  final bool enabled;

  const PressScale({super.key, required this.child, this.enabled = true});

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _pressed = false;

  void _set(bool value) {
    if (!widget.enabled || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// 섹션 제목 (예: "음식 취향 (복수 선택 가능)")
class SectionTitle extends StatelessWidget {
  final String title;
  final String? hint;

  const SectionTitle({super.key, required this.title, this.hint});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(title, style: AppText.headline),
          if (hint != null) ...[
            const SizedBox(width: 6),
            Text(hint!, style: AppText.small),
          ],
        ],
      ),
    );
  }
}
