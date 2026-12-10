import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_colors.dart';

/// 시·분 두 바퀴를 위아래로 굴려 시각을 고르는 아래 창. (안드로이드 기본 시계 다이얼 대신 쓴다)
/// - 바퀴는 24시간(00~23시)이고, 제목 오른쪽에 '오후 6시 30분'처럼 읽기 쉬운 말을 같이 보여 준다.
/// - 분은 [minuteInterval]분 단위. 지금 값이 그 단위에 없으면(예: 14:37) 그 값도 바퀴에 넣어서,
///   안 굴리고 [확인]을 누르면 그대로다.
/// - [date]를 주면 제목 아래에 그 날짜를 보여 준다. (날짜를 먼저 고르고 시간을 고를 때)
/// 바깥을 눌러 닫거나 [취소]를 누르면 null.
Future<TimeOfDay?> showWheelTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  String title = '시간 선택',
  DateTime? date,
  int minuteInterval = 5,
}) {
  return showModalBottomSheet<TimeOfDay>(
    context: context,
    // 작은 화면·큰 글씨에서도 잘리지 않게 내용만큼 늘린다. (모양·손잡이는 앱 테마의 bottomSheetTheme)
    isScrollControlled: true,
    builder: (_) => WheelTimePickerSheet(
      initialTime: initialTime,
      title: title,
      date: date,
      minuteInterval: minuteInterval,
    ),
  );
}

/// '오후 6시 30분'처럼 오전·오후를 붙인 말 (자정은 오전 12시, 정오는 오후 12시)
String readableTime(TimeOfDay t) {
  final ampm = t.hour < 12 ? '오전' : '오후';
  final hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return t.minute == 0 ? '$ampm $hour시' : '$ampm $hour시 ${t.minute}분';
}

/// 분 바퀴의 값: [interval]분 단위에, [current]가 그 단위에 없으면 [current]도 넣는다.
List<int> wheelMinutes(int current, int interval) {
  final values = [for (var m = 0; m < 60; m += interval) m];
  if (!values.contains(current)) {
    values
      ..add(current)
      ..sort();
  }
  return values;
}

class WheelTimePickerSheet extends StatefulWidget {
  final TimeOfDay initialTime;
  final String title;
  final DateTime? date;
  final int minuteInterval;

  const WheelTimePickerSheet({
    super.key,
    required this.initialTime,
    this.title = '시간 선택',
    this.date,
    this.minuteInterval = 5,
  }) : assert(minuteInterval > 0 && 60 % minuteInterval == 0);

  @override
  State<WheelTimePickerSheet> createState() => _WheelTimePickerSheetState();
}

class _WheelTimePickerSheetState extends State<WheelTimePickerSheet> {
  // ── 바퀴 모양 (2026-11-26 사용자가 준 아이폰식 바퀴 사진에 맞춤) ──
  // 가운데 줄은 크게, 위아래 한 줄은 작고 조금 납작하게(원통처럼) 보이고, 그 바깥 줄은 판 끝 여백에 가려 안 보인다.
  // 사진 비율: 위아래 줄 글자는 가운데의 높이 63%·폭 77%, 줄 간격은 가운데 글자 높이의 1.7배.

  /// 판 높이와, 그 가운데에서 바퀴가 그려지는 높이 (위아래 남는 곳은 판의 연회색 여백)
  static const double _panelHeight = 190;
  static const double _wheelHeight = 150;

  /// 한 줄 높이 (굴리는 거리 기준). 바퀴 높이의 1/3보다 커서 가만히 있을 때는 세 줄만 그려진다.
  static const double _itemExtent = 56;

  /// 원통 지름 ÷ 바퀴 높이. 작을수록 많이 휘어서 위아래 줄이 납작해진다.
  static const double _diameterRatio = 1.87;
  static const double _perspective = 0.003;

  /// 가운데 줄 확대 (위아래 줄보다 이만큼 크게)
  static const double _magnification = 1.25;

  /// 위아래 줄이 화면에 그려지는 위치 (가운데에서 떨어진 거리). 양옆 눈금의 긴 선을 여기에 맞춘다.
  /// ListWheelScrollView와 같은 계산: 각도 = 거리 ÷ (바퀴 높이/2) × 보이는 최대 각도, 원통 투영 + 원근
  static final double _rowOffset = () {
    const radius = _wheelHeight * _diameterRatio / 2;
    final maxAngle = _diameterRatio < 1 ? math.pi / 2 : math.asin(1 / _diameterRatio);
    final angle = _itemExtent / (_wheelHeight / 2) * maxAngle;
    return radius * math.sin(angle) / (1 + _perspective * radius * (1 - math.cos(angle)));
  }();

  /// 바퀴 숫자: 얇은 글씨(400). 크기는 위 글자 크기 단계의 예외 (바퀴는 숫자가 커야 굴리기 쉽다)
  static const TextStyle _numberStyle = TextStyle(
    fontFamily: AppText.fontFamily,
    fontSize: 35,
    fontWeight: FontWeight.w400,
    height: 1.0,
    color: AppColors.textPrimary,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  late final List<int> _hours = [for (var h = 0; h < 24; h++) h];
  late final List<int> _minutes = wheelMinutes(widget.initialTime.minute, widget.minuteInterval);

  late int _hour;
  late int _minute;
  late final FixedExtentScrollController _hourController;
  late final FixedExtentScrollController _minuteController;

  @override
  void initState() {
    super.initState();
    _hour = widget.initialTime.hour;
    _minute = widget.initialTime.minute;
    _hourController = FixedExtentScrollController(initialItem: _hours.indexOf(_hour));
    _minuteController = FixedExtentScrollController(initialItem: _minutes.indexOf(_minute));
  }

  @override
  void dispose() {
    _hourController.dispose();
    _minuteController.dispose();
    super.dispose();
  }

  /// [확인]: 바퀴가 아직 돌고 있어도 지금 가운데 줄에 있는 값으로 정한다.
  void _confirm() {
    final hour = _hourController.hasClients ? _hours[_hourController.selectedItem % _hours.length] : _hour;
    final minute =
        _minuteController.hasClients ? _minutes[_minuteController.selectedItem % _minutes.length] : _minute;
    Navigator.of(context).pop(TimeOfDay(hour: hour, minute: minute));
  }

  /// 한 바퀴 (끝없이 돈다: 23시 다음은 00시, 55분 다음은 00분)
  Widget _wheel({
    required FixedExtentScrollController controller,
    required List<int> values,
    required String semanticsLabel,
    required ValueChanged<int> onChanged,
  }) {
    return Semantics(
      label: semanticsLabel,
      child: ListWheelScrollView.useDelegate(
        controller: controller,
        itemExtent: _itemExtent,
        physics: const FixedExtentScrollPhysics(),
        diameterRatio: _diameterRatio,
        perspective: _perspective,
        // 가운데 줄은 크게·진하게, 나머지는 연한 회색 (아이폰 바퀴처럼)
        useMagnifier: true,
        magnification: _magnification,
        overAndUnderCenterOpacity: 0.22,
        onSelectedItemChanged: (index) {
          HapticFeedback.selectionClick();
          setState(() => onChanged(values[index]));
        },
        childDelegate: ListWheelChildLoopingListDelegate(
          children: [
            for (final value in values)
              Center(child: Text(value.toString().padLeft(2, '0'), style: _numberStyle)),
          ],
        ),
      ),
    );
  }

  Widget _dot() => Container(
        width: 5,
        height: 5,
        decoration: const BoxDecoration(color: AppColors.textTertiary, shape: BoxShape.circle),
      );

  @override
  Widget build(BuildContext context) {
    final date = widget.date;
    // 판은 연회색이고 가운데만 흰빛 (원통에 빛이 비친 것처럼)
    const edge = AppColors.dividerSoft;
    final fade = edge.withValues(alpha: 0);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.title, style: AppText.title3),
                      if (date != null)
                        Text(
                          '${date.month}월 ${date.day}일 (${_weekdays[date.weekday - 1]})',
                          style: AppText.caption,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  readableTime(TimeOfDay(hour: _hour, minute: _minute)),
                  style: AppText.bodyStrong.copyWith(color: AppColors.primaryText),
                ),
              ],
            ),
            const SizedBox(height: 16),
            // 큰 글씨 설정에서도 숫자가 줄 높이를 넘지 않게 조금만 키운다.
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.2,
              child: Container(
                height: _panelHeight,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [edge, edge, AppColors.background, edge, edge],
                    stops: [0, 0.1, 0.5, 0.9, 1],
                  ),
                ),
                child: Stack(
                  children: [
                    // 양옆 눈금 (줄마다 긴 선, 가운데 고른 줄의 선이 가장 진하다)
                    Positioned.fill(
                      child: CustomPaint(painter: _RulerPainter(rowOffset: _rowOffset)),
                    ),
                    Center(
                      child: SizedBox(
                        height: _wheelHeight,
                        child: Row(
                          children: [
                            Expanded(
                              child: _wheel(
                                controller: _hourController,
                                values: _hours,
                                semanticsLabel: '시',
                                onChanged: (hour) => _hour = hour,
                              ),
                            ),
                            SizedBox(
                              width: 20,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [_dot(), const SizedBox(height: 12), _dot()],
                              ),
                            ),
                            Expanded(
                              child: _wheel(
                                controller: _minuteController,
                                values: _minutes,
                                semanticsLabel: '분',
                                onChanged: (minute) => _minute = minute,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // 판 위아래 여백은 판 색으로 가리고, 바퀴 끝으로 굴러 나가는 줄은 거기서 흐려진다
                    // (굴리는 손가락은 아래 바퀴로 그대로 간다)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [edge, edge, fade, fade, edge, edge],
                              stops: const [0, 0.105, 0.145, 0.855, 0.895, 1],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    child: const Text('취소'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: _confirm,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    child: const Text('확인'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 바퀴 판 양옆의 자 눈금: 촘촘한 짧은 선 + 줄마다 긴 선. 가운데(고른 줄)의 긴 선은 더 진하다.
class _RulerPainter extends CustomPainter {
  /// 위아래 줄이 그려지는 위치 (가운데에서 떨어진 거리)
  final double rowOffset;

  const _RulerPainter({required this.rowOffset});

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height / 2;
    final step = rowOffset / 6;
    final count = (centerY / step).floor();

    final tick = Paint()
      ..color = AppColors.textTertiary.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    final row = Paint()
      ..color = AppColors.textTertiary.withValues(alpha: 0.7)
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    final center = Paint()
      ..color = AppColors.textTertiary
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    for (var i = -count; i <= count; i++) {
      final y = centerY + i * step;
      final isRow = i % 6 == 0;
      final paint = i == 0 ? center : (isRow ? row : tick);
      final length = isRow ? 24.0 : 7.0;
      canvas
        ..drawLine(Offset(0, y), Offset(length, y), paint)
        ..drawLine(Offset(size.width, y), Offset(size.width - length, y), paint);
    }
  }

  @override
  bool shouldRepaint(_RulerPainter oldDelegate) => oldDelegate.rowOffset != rowOffset;
}
