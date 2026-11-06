import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../data/dummy_data.dart';
import '../models/models.dart';
import '../services/preference_service.dart';
import '../widgets/option_grid.dart';
import '../widgets/primary_button.dart';
import '../widgets/selectable_chip.dart';
import '../widgets/step_scaffold.dart';
import 'analyzing_screen.dart';

/// 마지막 취향 선택 단계: 피하고 싶은 요소가 있나요?
/// [editingProfile]이면 마이페이지 '내 취향' 편집으로, 저장 후 마이페이지로 돌아간다.
class AvoidScreen extends StatefulWidget {
  final CourseFlowData data;
  final int stepIndex;
  final int stepTotal;
  final bool editingProfile;

  const AvoidScreen({
    super.key,
    required this.data,
    required this.stepIndex,
    required this.stepTotal,
    this.editingProfile = false,
  });

  @override
  State<AvoidScreen> createState() => _AvoidScreenState();
}

class _AvoidScreenState extends State<AvoidScreen> {
  final Set<String> _selected = {};
  final Set<String> _dietary = {};
  late String _dietaryNote;

  final PreferenceService _preferenceService = PreferenceService();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _selected.addAll(widget.data.avoidFactors);
    _dietary.addAll(widget.data.dietaryRestrictions);
    _dietaryNote = widget.data.dietaryNote;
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
      await _preferenceService.save(widget.data.toPreferences());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('내 취향으로 저장했어요. 마이페이지에서 바꿀 수 있어요.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('취향을 저장하지 못했어요.\n$e')),
      );
    }
  }

  Future<void> _submit() async {
    if (_saving) return;

    widget.data
      ..avoidFactors.clear()
      ..avoidFactors.addAll(_selected)
      ..dietaryRestrictions.clear()
      ..dietaryRestrictions.addAll(_dietary)
      ..dietaryNote = _dietaryNote.trim();

    // '내 취향'은 마이페이지에서만 저장한다. 코스 흐름에서 고른 취향은 이번 약속에만 쓴다.
    if (widget.editingProfile) {
      setState(() => _saving = true);
      try {
        await _preferenceService.save(widget.data.toPreferences());
      } catch (e) {
        if (!mounted) return;
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('취향을 저장하지 못했어요.\n$e')),
        );
        return;
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('내 취향을 저장했어요.')),
      );
      // 피할 요소 → 취향 화면까지 닫고 마이페이지로
      Navigator.of(context)
        ..pop()
        ..pop();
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
        title: widget.editingProfile ? '내 취향 편집' : '취향 선택',
        stepIndex: widget.stepIndex,
        stepTotal: widget.stepTotal,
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
              const SizedBox(height: 20),
              ...OptionSets.avoidFactors.map(
                    (label) => SelectableCheckRow(
                  label: label,
                  selected: _selected.contains(label),
                  onTap: () => setState(() {
                    _selected.contains(label)
                        ? _selected.remove(label)
                        : _selected.add(label);
                  }),
                ),
              ),
              const SizedBox(height: 24),
              const Text(
                '못 먹는 음식 · 알레르기',
                style: AppText.headline,
              ),
              const SizedBox(height: 6),
              const Text(
                '해당 업종의 가게는 추천에서 빼드려요',
                style: AppText.label,
              ),
              const SizedBox(height: 14),
              OptionGrid(
                options: OptionSets.dietaryRestrictions,
                selected: _dietary,
                childAspectRatio: 2.4,
                onToggle: (o) => setState(() {
                  _dietary.contains(o) ? _dietary.remove(o) : _dietary.add(o);
                }),
              ),
              const SizedBox(height: 14),
              CustomNoteField(
                hintText: '그 밖에 못 먹는 음식이 있나요?\n예: 오이, 가지',
                initialValue: _dietaryNote,
                onChanged: (value) => _dietaryNote = value,
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
        bottomButton: PrimaryButton(
          label: widget.editingProfile ? '저장하기' : '취향 분석하기',
          onPressed: _saving ? null : _submit,
        ),
      ),
    );
  }
}