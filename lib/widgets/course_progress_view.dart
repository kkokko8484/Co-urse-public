import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_colors.dart';
import '../services/course_api_service.dart';
import '../utils/kst.dart';

/// 상황별 코스 만들기 진행 화면 (분석 화면, 저장된 취향으로 바로 추천, 다시 추천).
/// [step]: CourseApiService.progressSteps 중 지금 단계 (0부터). 다 끝났으면 단계 수와 같다.
class CourseProgressView extends StatelessWidget {
  final int step;

  /// 다 끝나 진행률이 100%까지 찼을 때 한 번 ([CourseBuildingView.onFull])
  final VoidCallback? onFull;

  const CourseProgressView({super.key, required this.step, this.onFull});

  @override
  Widget build(BuildContext context) {
    return CourseBuildingView(
      steps: CourseApiService.progressSteps,
      step: step,
      title: '코스를 만들고 있어요',
      subtitle: '취향과 동선을 맞춰 보는 중이에요. 잠시만 기다려 주세요.',
      doneTitle: '코스가 완성됐어요',
      onFull: onFull,
    );
  }
}

/// 친구들과 함께: 모두에게 맞춘 코스를 만드는 동안 보여 주는 화면 (2026-12-03 최종 방식은 코스 1개, 예전 방식은 후보 3개).
/// 후보는 참여자 중 한 명의 앱이 만들어서 다른 폰은 실제 단계를 알 수 없다.
/// 그래서 만들기 시작한 시각([startedAt])부터 지난 시간으로 단계를 짐작해 모두 같은 화면을 본다.
class GroupCourseBuildingView extends StatefulWidget {
  /// 만들기 시작한 시각 (한국 시각, GroupSession.generatingAt)
  final DateTime? startedAt;

  const GroupCourseBuildingView({super.key, this.startedAt});

  static const List<String> steps = [
    '모두의 취향 모으기',
    '다 같이 갈 수 있는 조건 맞추기',
    '칸마다 장소 후보 찾기',
    '모두에게 맞는 조합 고르기',
    '멤버별 추천 이유 쓰기',
  ];

  /// 각 단계가 시작된다고 보는 시각 (만들기 시작부터 초). 마지막 단계는 끝날 때까지 이어진다.
  static const List<int> _stepStartsAt = [0, 3, 8, 16, 32];

  @override
  State<GroupCourseBuildingView> createState() => _GroupCourseBuildingViewState();
}

class _GroupCourseBuildingViewState extends State<GroupCourseBuildingView> {
  late final DateTime _openedAt = Kst.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  int get _step {
    // 시작 시각을 모르면(옛 모임) 이 화면을 연 때부터 센다. 폰 시계가 어긋나 미래로 나오면 0초로 본다.
    final start = widget.startedAt ?? _openedAt;
    final seconds = math.max(0, Kst.now().difference(start).inSeconds);
    var step = 0;
    for (var i = 0; i < GroupCourseBuildingView._stepStartsAt.length; i++) {
      if (seconds >= GroupCourseBuildingView._stepStartsAt[i]) step = i;
    }
    return step;
  }

  @override
  Widget build(BuildContext context) {
    return CourseBuildingView(
      steps: GroupCourseBuildingView.steps,
      step: _step,
      title: '코스를 만들고 있어요',
      subtitle: '모두의 취향을 모아 다 같이 만족할 코스를 준비하고 있어요.',
      doneTitle: '코스가 나왔어요',
    );
  }
}

/// 친구들과 함께: 의견(좋아요·수정 요청)을 한 번에 합쳐 확정하는 동안 보여 주는 화면 (2026-12-10 시안 A안).
/// 전에는 코스 밑 작은 상자에 글과 뱅글이만 떴다. 처음 만들기 화면과 같은 모양으로 대기실 대신 화면 전체에 띄운다.
/// 합치기는 한 앱이 맡아서 다른 폰은 실제 단계를 모른다. 맡은 시각([startedAt], GroupSession.mergingAt)부터 지난 시간으로 짐작한다.
class GroupOpinionMergingView extends StatefulWidget {
  /// 합치기를 맡은 시각 (한국 시각). 서버 시각이 아직 안 왔으면 null
  final DateTime? startedAt;

  const GroupOpinionMergingView({super.key, this.startedAt});

  /// 실제 합치는 순서 (GroupService._finishOpinions → GroupRecommendService.mergeOpinions → 확정)
  static const List<String> steps = [
    '모두의 의견 모으기',
    '요청한 칸 새 장소 찾기',
    '모두에게 맞는 조합 고르기',
    '실제 길로 확인하기',
    '확정 코스 정리하기',
  ];

  /// 각 단계가 시작된다고 보는 시각 (맡은 때부터 초). 마지막 단계는 끝날 때까지 이어진다.
  static const List<int> _stepStartsAt = [0, 2, 6, 11, 16];

  /// [seconds]초 지났을 때의 단계 (테스트용으로 열어 둔다)
  static int stepAt(int seconds) {
    var step = 0;
    for (var i = 0; i < _stepStartsAt.length; i++) {
      if (seconds >= _stepStartsAt[i]) step = i;
    }
    return step;
  }

  @override
  State<GroupOpinionMergingView> createState() => _GroupOpinionMergingViewState();
}

class _GroupOpinionMergingViewState extends State<GroupOpinionMergingView> {
  late final DateTime _openedAt = Kst.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 시작 시각을 모르면 이 화면을 연 때부터 센다. 폰 시계가 어긋나 미래로 나오면 0초로 본다.
    final start = widget.startedAt ?? _openedAt;
    final seconds = math.max(0, Kst.now().difference(start).inSeconds);
    return CourseBuildingView(
      steps: GroupOpinionMergingView.steps,
      step: GroupOpinionMergingView.stepAt(seconds),
      title: '모두의 의견을 합치고 있어요',
      subtitle: '아무도 손해 보지 않게 맞춰 보는 중이에요.',
      doneTitle: '코스가 확정됐어요',
    );
  }
}

/// 코스 만드는 중 화면: 둥근 진행률(%) + 제목 + 단계 목록.
/// 진행률은 실제 단계에 맞춰 오르고, 한 단계 안에서도 다음 단계 직전까지 천천히 차오른다.
class CourseBuildingView extends StatefulWidget {
  final List<String> steps;

  /// 지금 단계 (0부터). steps.length 이상이면 완료.
  final int step;
  final String title;
  final String subtitle;
  final String doneTitle;

  /// 다 끝나([step]이 단계 수 이상) 보이는 진행률이 100%에 닿았을 때 한 번 부른다.
  /// 2026-12-11: 전에는 화면 쪽이 0.6초만 기다리고 넘어가서 100%가 되기 전에 결과 화면이 떴다.
  final VoidCallback? onFull;

  const CourseBuildingView({
    super.key,
    required this.steps,
    required this.step,
    required this.title,
    required this.subtitle,
    required this.doneTitle,
    this.onFull,
  });

  @override
  State<CourseBuildingView> createState() => _CourseBuildingViewState();
}

class _CourseBuildingViewState extends State<CourseBuildingView> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _last = Duration.zero;

  /// 화면에 보이는 진행률 (0~1)
  double _shown = 0;

  /// 다 끝난 뒤 100%까지 채우기: 시작한 진행률과 지난 시간 (초). null이면 아직 안 끝남
  double? _finishFrom;
  double _finishT = 0;

  /// 남은 만큼을 이 시간 동안 채운다 (어디서 끝나든 같은 속도로 보이게)
  static const double _finishSeconds = 0.6;

  bool _notifiedFull = false;

  bool get _done => widget.step >= widget.steps.length;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (dt <= 0) return;

    final n = widget.steps.length;
    final step = widget.step.clamp(0, n);
    final floor = step / n;
    final cap = (step + 1) / n - 0.02;

    double next;
    if (_done) {
      // 다 끝났으면 지금 자리에서 100%까지 정해진 시간 동안 부드럽게 채운다
      final from = _finishFrom ??= _shown;
      _finishT += dt;
      final t = (_finishT / _finishSeconds).clamp(0.0, 1.0);
      next = from + (1 - from) * Curves.easeOutCubic.transform(t);
      if (t >= 1) next = 1;
    } else if (_shown < floor) {
      // 단계가 넘어갔으면 그 단계 시작점까지 빠르게
      next = _shown + (floor - _shown) * (1 - math.exp(-dt / 0.25));
    } else {
      // 단계 안에서는 다음 단계 직전까지 천천히
      next = _shown + (cap - _shown) * (1 - math.exp(-dt / 5.0));
    }
    next = next.clamp(0.0, 1.0);

    // 보이는 숫자가 바뀔 때만 다시 그린다.
    if ((next * 100).floor() != (_shown * 100).floor() || (next - _shown).abs() > 0.002) {
      setState(() => _shown = next);
    } else {
      _shown = next;
    }
    if (_shown >= 1 && !_notifiedFull) {
      _notifiedFull = true;
      // 100%가 화면에 실제로 그려진 뒤에 알린다
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onFull?.call();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final percent = (_shown * 100).floor();

    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // ── 둥근 진행률 ──
                  SizedBox(
                    width: 184,
                    height: 184,
                    child: CustomPaint(
                      painter: _RingPainter(progress: _shown),
                      child: Center(
                        // 숫자는 얇게(앱 글꼴에서 가장 얇은 Regular), %도 숫자와 같은 크기로
                        child: Text(
                          '$percent%',
                          style: const TextStyle(
                            fontSize: 44,
                            fontWeight: FontWeight.w400,
                            color: AppColors.textPrimary,
                            letterSpacing: -1,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 32),
                  // ── 제목 + 설명 ──
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    child: Text(
                      _done ? widget.doneTitle : widget.title,
                      key: ValueKey(_done),
                      textAlign: TextAlign.center,
                      style: AppText.title3,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    widget.subtitle,
                    textAlign: TextAlign.center,
                    style: AppText.caption,
                  ),
                  const SizedBox(height: 28),
                  // ── 단계 목록 ──
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(AppRadius.xl),
                      boxShadow: const [
                        BoxShadow(color: Color(0x0F000000), blurRadius: 24, offset: Offset(0, 8)),
                      ],
                    ),
                    child: Column(
                      children: [
                        for (var i = 0; i < widget.steps.length; i++) ...[
                          if (i > 0) const SizedBox(height: 14),
                          _StepRow(
                            label: widget.steps[i],
                            state: i < widget.step
                                ? _StepState.done
                                : (i == widget.step ? _StepState.current : _StepState.waiting),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _StepState { done, current, waiting }

class _StepRow extends StatelessWidget {
  final String label;
  final _StepState state;

  const _StepRow({required this.label, required this.state});

  @override
  Widget build(BuildContext context) {
    final Widget mark;
    switch (state) {
      case _StepState.done:
        mark = Container(
          key: const ValueKey('done'),
          width: 24,
          height: 24,
          decoration: const BoxDecoration(color: AppColors.success, shape: BoxShape.circle),
          child: const Icon(Icons.check_rounded, size: 16, color: Colors.white),
        );
      case _StepState.current:
        mark = Container(
          key: const ValueKey('current'),
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: AppColors.primarySoft,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.primary, width: 2),
          ),
        );
      case _StepState.waiting:
        mark = Container(
          key: const ValueKey('waiting'),
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.divider, width: 2),
          ),
        );
    }

    return Row(
      children: [
        AnimatedSwitcher(duration: const Duration(milliseconds: 200), child: mark),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: state == _StepState.current ? FontWeight.w600 : FontWeight.w500,
              color: state == _StepState.waiting ? AppColors.textTertiary : AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

/// 회색 바탕 고리 위에 주황 진행 고리 (12시 방향부터 시계 방향, 끝은 둥글게)
class _RingPainter extends CustomPainter {
  final double progress;

  _RingPainter({required this.progress});

  static const double _stroke = 16;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final arcRect = rect.deflate(_stroke / 2);

    canvas.drawArc(
      arcRect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke
        ..color = AppColors.divider.withValues(alpha: 0.6),
    );

    if (progress <= 0) return;
    canvas.drawArc(
      arcRect,
      -math.pi / 2,
      math.pi * 2 * progress.clamp(0.0, 1.0),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke
        ..strokeCap = StrokeCap.round
        ..color = AppColors.primary,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) => oldDelegate.progress != progress;
}
