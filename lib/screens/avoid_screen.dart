import 'dart:async';

import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../data/dummy_data.dart';
import '../models/models.dart';
import '../services/preference_service.dart';
import '../widgets/option_grid.dart';
import '../widgets/primary_button.dart';
import '../widgets/step_scaffold.dart';
import 'analyzing_screen.dart';

/// 마지막 취향 선택 단계: 피하고 싶은 요소가 있나요?
/// [editingProfile]이면 마이페이지 '내 취향' 편집으로, 저장하면 true로 닫힌다 (취향 화면도 따라 닫힌다).
/// 2026-12-03 설문 바꾸기 회의: 못 먹는 음식·알레르기는 취향 화면의 음식 취향 바로 아래로 옮겼다 (PreferenceScreen).
class AvoidScreen extends StatefulWidget {
  final CourseFlowData data;
  final int stepIndex;
  final int stepTotal;
  final bool editingProfile;

  /// 가입 마무리의 마지막 단계 (sign_up_flow.dart). 저장 버튼이 '가입 완료'가 된다.
  final bool signUp;

  /// 예전 설문으로 고른 취향을 새 설문으로 다시 고르는 마지막 단계 (sign_up_flow.dart, 2026-12-03)
  final bool retake;

  const AvoidScreen({
    super.key,
    required this.data,
    required this.stepIndex,
    required this.stepTotal,
    this.editingProfile = false,
    this.signUp = false,
    this.retake = false,
  });

  @override
  State<AvoidScreen> createState() => _AvoidScreenState();
}

class _AvoidScreenState extends State<AvoidScreen> {
  final Set<String> _selected = {};

  // 저장할 때 처음 만든다 (화면만 그릴 때는 Firebase를 건드리지 않게: 위젯 테스트에서 이 화면을 띄울 수 있다)
  late final PreferenceService _preferenceService = PreferenceService();
  bool _saving = false;

  /// 2026-11-24 버그 점검 H11: 와이파이가 끊기면 Firestore 저장이 서버 응답을 기다리느라 끝나지 않아
  /// 버튼이 계속 돌았다. 이 시간이 지나면 손을 떼고 안내한다.
  static const Duration _saveTimeout = Duration(seconds: 15);

  /// 이번 코스에 술집(2차) 칸을 골랐으면 '술자리'는 고를 수 없다 (내 취향 편집은 해당 없음)
  bool get _barChosen => !widget.editingProfile && widget.data.wantsBar;

  List<String> get _avoidOptions =>
      [for (final f in OptionSets.avoidFactors) if (!(_barChosen && f == '술자리')) f];

  @override
  void initState() {
    super.initState();
    // 화면에 있는 것만 (2026-12-03에 뺀 '걷는 거리가 먼 곳' 등은 저장한 취향을 읽을 때 이미 옮겨진다)
    _selected.addAll(widget.data.avoidFactors.where(OptionSets.avoidFactors.contains));
    if (_barChosen) _selected.remove('술자리');
  }

  /// 저장된 취향이 없는 로그인 사용자에게 처음 한 번만,
  /// 방금 설문한 취향을 '내 취향'으로 저장할지 묻는다.
  Future<void> _offerSaveOnce() async {
    setState(() => _saving = true);
    bool shouldOffer = false;
    try {
      shouldOffer = await _preferenceService.shouldOfferSaveOnce();
    } catch (e) {
      debugPrint('취향 저장 제안 확인 실패: $e');
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (!shouldOffer) return;

    await _preferenceService.markSaveOffered();
    if (!mounted) return;

    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('내 취향으로 저장할까요?'),
        content: const Text(
          '방금 고른 취향을 내 정보에 저장해 두면\n다음부터 설문 없이 바로 추천받을 수 있어요.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('괜찮아요'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('저장하기'),
          ),
        ],
      ),
    );

    if (save != true) return;

    try {
      await _preferenceService.save(widget.data.toPreferences()).timeout(_saveTimeout);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('내 취향으로 저장했어요. 마이페이지에서 바꿀 수 있어요.')),
      );
    } on TimeoutException {
      // 기다리지 않고 추천으로 넘어간다. (저장은 이 폰에 먼저 들어가고, 연결되면 서버에도 저장된다)
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('인터넷 연결을 확인해 주세요. 연결되면 내 취향이 저장돼요.')),
      );
    } catch (e) {
      debugPrint('취향 저장 실패: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('취향을 저장하지 못했어요. 잠시 후 다시 시도해 주세요.')),
      );
    }
  }

  Future<void> _submit() async {
    if (_saving) return;

    // 못 먹는 음식·알레르기는 앞의 취향 화면에서 이미 넣었다
    widget.data
      ..avoidFactors.clear()
      ..avoidFactors.addAll(_selected);

    // '내 취향'은 마이페이지에서만 저장한다. 코스 흐름에서 고른 취향은 이번 약속에만 쓴다.
    if (widget.editingProfile) {
      setState(() => _saving = true);
      try {
        await _preferenceService.save(widget.data.toPreferences()).timeout(_saveTimeout);
      } on TimeoutException {
        if (!mounted) return;
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('인터넷 연결을 확인해 주세요. 연결되면 내 취향이 저장돼요.')),
        );
        return;
      } catch (e) {
        debugPrint('내 취향 저장 실패: $e');
        if (!mounted) return;
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('취향을 저장하지 못했어요. 잠시 후 다시 시도해 주세요.')),
        );
        return;
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.retake
                ? '새 취향을 저장했어요.'
                : widget.signUp
                    ? '가입을 마쳤어요!'
                    : '내 취향을 저장했어요.',
          ),
        ),
      );
      // 저장했다고 알리며 닫는다. 취향 화면이 받아서 같이 닫히고, 연 쪽(마이페이지·가입 마무리)으로 돌아간다.
      Navigator.of(context).pop(true);
      return;
    }

    await _offerSaveOnce();
    if (!mounted) return;

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => AnalyzingScreen(data: widget.data),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);

    // 이 화면 안에서만 터치 효과(물결, 하이라이트, 버튼 그림자/오버레이) 제거
    return Theme(
      data: baseTheme.copyWith(
        splashFactory: NoSplash.splashFactory,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: (baseTheme.elevatedButtonTheme.style ?? const ButtonStyle()).copyWith(
            elevation: WidgetStateProperty.all(0),
            shadowColor: WidgetStateProperty.all(Colors.transparent),
            overlayColor: WidgetStateProperty.all(Colors.transparent),
            splashFactory: NoSplash.splashFactory,
          ),
        ),
      ),
      child: StepScaffold(
        title: widget.retake
            ? '취향 다시 고르기'
            : widget.signUp
                ? '회원가입'
                : widget.editingProfile
                    ? '내 취향 편집'
                    : '취향 선택',
        stepIndex: widget.stepIndex,
        stepTotal: widget.stepTotal,
        // M31: 내 취향 편집은 뒤로만 (흐름 중간에서도 열린다)
        showClose: !widget.editingProfile,
        body: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              const Text(
                '피하고 싶은 요소가 있나요?',
                style: AppText.title1,
              ),
              const SizedBox(height: 6),
              const Text(
                '해당되는 항목을 선택해주세요',
                style: AppText.label,
              ),
              if (_barChosen) ...[
                const SizedBox(height: 8),
                Text(
                  '술집(2차)을 골라서 \'술자리\'는 뺐어요',
                  style: AppText.small.copyWith(color: AppColors.textSecondary),
                ),
              ],
              const SizedBox(height: 20),
              // 술집(2차) 칸을 골랐으면 '술자리'는 목록에서 뺀다 (_avoidOptions)
              OptionChips(
                options: _avoidOptions,
                selected: _selected,
                onToggle: (o) => setState(() {
                  _selected.contains(o) ? _selected.remove(o) : _selected.add(o);
                }),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
        bottomButton: PrimaryButton(
          label: widget.signUp
              ? '가입 완료'
              : widget.editingProfile
                  ? '저장하기'
                  : '취향 분석하기',
          onPressed: _saving ? null : _submit,
        ),
      ),
    );
  }
}