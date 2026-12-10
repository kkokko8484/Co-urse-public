import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../services/course_api_service.dart';
import 'primary_button.dart';

/// 어느 탭의 로그인 안내인지 (가운데 그림과 문구가 다르다)
enum LoginPromptKind {
  /// 일정 탭: 추천 코스 카드를 줄인 그림
  schedule('로그인하고 일정을 모아 보세요', '저장한 코스와 모임 약속을 한곳에서 볼 수 있어요'),

  /// 마이페이지 탭: 사람 아이콘 둘레에 취향 칩
  profile('로그인하고 내 취향을 저장하세요', '취향에 맞춰 코스를 더 잘 추천해 드려요');

  final String title;
  final String message;
  const LoginPromptKind(this.title, this.message);
}

/// 로그인 전 일정·마이페이지 탭 화면.
/// 흰 바탕 가운데에 앱 모양 그림 + 제목·한 줄 설명, 아래에 [로그인]과 회원가입.
/// 두 탭이 같은 틀을 쓰고 그림과 문구만 [kind]로 바꾼다. 탭 제목 줄(TabHeader) 아래를 꽉 채운다.
class LoginPrompt extends StatelessWidget {
  final LoginPromptKind kind;
  final VoidCallback onLogin;
  final VoidCallback onSignUp;

  const LoginPrompt({
    super.key,
    required this.kind,
    required this.onLogin,
    required this.onSignUp,
  });

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.background,
      // 화면이 낮아도 넘치지 않게: 남는 높이는 가운데 칸이 차지하고, 모자라면 스크롤
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Column(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(height: 24),
                          kind == LoginPromptKind.schedule ? const _CourseArt() : const _TasteArt(),
                          const SizedBox(height: 28),
                          Text(kind.title, textAlign: TextAlign.center, style: AppText.title2),
                          const SizedBox(height: 6),
                          Text(
                            kind.message,
                            textAlign: TextAlign.center,
                            style: AppText.body.copyWith(color: AppColors.textSecondary),
                          ),
                          const SizedBox(height: 24),
                        ],
                      ),
                    ),
                    PrimaryButton(label: '로그인', onPressed: onLogin),
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: onSignUp,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: '처음이신가요?  '),
                              TextSpan(
                                text: '회원가입',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                  decoration: TextDecoration.underline,
                                  decorationColor: AppColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          style: AppText.label,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 그림 속 흰 카드·칩이 살짝 떠 보이는 그림자
const List<BoxShadow> _artShadow = [
  BoxShadow(color: Color(0x14191F28), blurRadius: 12, offset: Offset(0, 4)),
];

/// 일정 탭 그림: 추천 코스 화면을 줄인 모양 (주황 번호 + 연한 주황 점선 + 흰 카드 3장)
/// 카드 속 작은 네모는 식사·카페·활동 칸 색 (코스 카드의 사진 자리와 같은 색)
class _CourseArt extends StatelessWidget {
  const _CourseArt();

  static const double _rowHeight = 40;
  static const double _gap = 10;
  static const double _badge = 22;

  @override
  Widget build(BuildContext context) {
    const slots = ['식사', '카페', '활동'];
    const bars = [0.85, 0.65, 0.75]; // 글자 줄 길이 (조금씩 다르게)

    return SizedBox(
      width: 212,
      child: Stack(
        children: [
          // 번호를 잇는 점선: 첫 번호 가운데 → 마지막 번호 가운데
          const Positioned(
            left: _badge / 2 - 0.75,
            width: 1.5,
            top: _rowHeight / 2,
            bottom: _rowHeight / 2,
            child: CustomPaint(painter: _DashPainter()),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < slots.length; i++) ...[
                if (i > 0) const SizedBox(height: _gap),
                SizedBox(
                  height: _rowHeight,
                  child: Row(
                    children: [
                      Container(
                        width: _badge,
                        height: _badge,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
                        child: Text(
                          '${i + 1}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            height: 1,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _MiniCard(
                          color: CourseApiService.stopKinds[slots[i]]!.$3,
                          bar: bars[i],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// 흰 카드 한 장: 칸 색 네모 + 회색 글자 줄
class _MiniCard extends StatelessWidget {
  final Color color;

  /// 글자 줄 길이 (남는 폭에 대한 비율)
  final double bar;

  const _MiniCard({required this.color, required this.bar});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(11),
        boxShadow: _artShadow,
      ),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: bar,
              child: Container(
                height: 8,
                decoration: BoxDecoration(
                  color: AppColors.divider,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DashPainter extends CustomPainter {
  const _DashPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.primaryLine
      ..strokeWidth = size.width;
    final x = size.width / 2;
    for (var y = 0.0; y < size.height; y += 8) {
      canvas.drawLine(Offset(x, y), Offset(x, math.min(y + 4, size.height)), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter oldDelegate) => false;
}

/// 마이페이지 그림: 사람 아이콘 둘레에 떠 있는 취향 칩 3개
class _TasteArt extends StatelessWidget {
  const _TasteArt();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 236,
      height: 144,
      child: Stack(
        children: [
          Positioned(
            left: (236 - 74) / 2,
            top: 26,
            child: Container(
              width: 74,
              height: 74,
              decoration: const BoxDecoration(color: AppColors.primarySoft, shape: BoxShape.circle),
              child: const Icon(Icons.person_rounded, size: 36, color: AppColors.primary),
            ),
          ),
          const Positioned(left: 0, top: 10, child: _TasteChip('조용한')),
          const Positioned(right: 0, top: 44, child: _TasteChip('한식')),
          const Positioned(left: 18, bottom: 6, child: _TasteChip('걸어서 10분')),
        ],
      ),
    );
  }
}

class _TasteChip extends StatelessWidget {
  final String label;
  const _TasteChip(this.label);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(999),
        boxShadow: _artShadow,
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          height: 1.3,
          color: AppColors.textPrimary,
        ),
      ),
    );
  }
}
