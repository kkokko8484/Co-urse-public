import 'package:flutter/material.dart';

import '../app_colors.dart';

/// 모임 대기실의 '주인공' 칸 모양
enum HonoreePromptMode {
  /// 안 보인다
  hidden,

  /// 방장에게 묻는 띠: [주인공 고르기] [없어요]
  ask,

  /// 한 줄: '주인공 없음' 또는 '주인공 ○○ · 취향 2배'
  collapsed,
}

/// 모임 대기실의 '주인공' 칸 (2026-12-08 주인공 지정 시안 D안).
/// - 방장에게: 친구가 한 명이라도 들어오면 화면 안에서 한 번 묻는다 (팝업 아님, 모든 모임).
///   [주인공 고르기]는 고르기 팝업을 열고, [없어요]를 누르면 한 줄로 접힌다.
/// - 접힌 줄을 누르면 언제든 정하거나 바꾼다 (방장만, 응답을 모으는 동안만).
/// - 친구(방장이 아닌 사람)에게는 주인공이 정해졌을 때만 누가 주인공인지 보여 준다.
/// 전에는 방장에게만 '친구를 누르면 주인공으로 지정할 수 있어요' 회색 글자 한 줄이 있어서,
/// 말해 주지 않으면 몰랐다 (피드백 12/7). 축하할 날에만 저절로 뜨던 팝업(G10)도 이 띠로 바꿨다.
class HonoreePrompt extends StatelessWidget {
  final HonoreePromptMode mode;

  /// 주인공 이름 (정하지 않았으면 null)
  final String? honoreeName;

  /// 방장이고 응답을 모으는 중이면 true. 접힌 줄에 '정하기'·'바꾸기'가 붙고 누를 수 있다.
  final bool canEdit;

  /// [주인공 고르기] 또는 접힌 줄을 눌렀을 때 (고르기 팝업을 연다)
  final VoidCallback? onPick;

  /// [없어요]를 눌렀을 때 (한 줄로 접는다)
  final VoidCallback? onNone;

  static const askTitle = '오늘 주인공이 있나요?';
  static const askBody = '생일처럼 축하받을 친구가 있으면 골라 주세요. 그 친구 취향을 2배로 챙겨요.';
  static const pickLabel = '주인공 고르기';
  static const noneLabel = '없어요';
  static const noHonoreeText = '주인공 없음';

  const HonoreePrompt({
    super.key,
    required this.mode,
    this.honoreeName,
    this.canEdit = false,
    this.onPick,
    this.onNone,
  });

  /// 어떤 모양으로 보일지 정한다.
  /// - 응답을 모으는 동안만 보인다 (후보를 만든 뒤에는 주인공을 바꿀 수 없다).
  /// - 주인공이 있으면 모두에게 한 줄로 보인다.
  /// - 주인공이 없으면 방장에게만: 친구가 들어오기 전엔 숨기고, 아직 답하지 않았으면 묻고, 답했으면 한 줄.
  /// [answered]: 이 기기에서 방장이 이미 답했는지 ([없어요]·고르기). 불러오는 중이면 null (묻는 띠가 깜빡이지 않게 숨긴다)
  static HonoreePromptMode modeFor({
    required bool isHost,
    required bool collecting,
    required bool hasHonoree,
    required int memberCount,
    required bool? answered,
  }) {
    if (!collecting) return HonoreePromptMode.hidden;
    if (hasHonoree) return HonoreePromptMode.collapsed;
    if (!isHost || memberCount < 2 || answered == null) return HonoreePromptMode.hidden;
    return answered ? HonoreePromptMode.collapsed : HonoreePromptMode.ask;
  }

  @override
  Widget build(BuildContext context) {
    switch (mode) {
      case HonoreePromptMode.hidden:
        return const SizedBox.shrink();
      case HonoreePromptMode.ask:
        return _ask();
      case HonoreePromptMode.collapsed:
        return _collapsed();
    }
  }

  Widget _ask() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.primarySoftBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.star_outline_rounded, size: 20, color: AppColors.primaryDark),
              SizedBox(width: 6),
              Expanded(child: Text(askTitle, style: AppText.headline)),
            ],
          ),
          const SizedBox(height: 6),
          const Text(askBody, style: AppText.caption),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: onPick,
                  style: ElevatedButton.styleFrom(minimumSize: const Size(0, 42)),
                  child: const Text(pickLabel),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: onNone,
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42)),
                  child: const Text(noneLabel),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _collapsed() {
    final name = honoreeName;
    return Material(
      color: AppColors.background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: const BorderSide(color: AppColors.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canEdit ? onPick : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                name == null ? Icons.star_outline_rounded : Icons.star_rounded,
                size: 18,
                color: name == null ? AppColors.textSecondary : AppColors.primaryDark,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  name == null
                      ? const TextSpan(text: noHonoreeText)
                      : TextSpan(
                          children: [
                            const TextSpan(text: '주인공 '),
                            TextSpan(
                              text: name,
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const TextSpan(text: ' · 취향 2배'),
                          ],
                        ),
                  style: AppText.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (canEdit) ...[
                const SizedBox(width: 8),
                Text(
                  name == null ? '정하기' : '바꾸기',
                  style: AppText.caption.copyWith(
                    color: AppColors.primaryText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.textTertiary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
