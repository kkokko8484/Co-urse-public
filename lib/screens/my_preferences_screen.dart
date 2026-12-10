import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../data/dummy_data.dart';
import '../data/food_catalog.dart';
import '../data/survey_values.dart';
import '../models/models.dart';
import '../services/place_conditions.dart';
import '../services/preference_service.dart';
import '../widgets/primary_button.dart';
import 'preference_screen.dart';

/// 마이페이지 > 내 취향: 저장된 취향 요약 + 편집
class MyPreferencesScreen extends StatelessWidget {
  const MyPreferencesScreen({super.key});

  void _edit(BuildContext context, UserPreferences? saved) {
    final data = CourseFlowData(mode: FlowMode.solo);
    if (saved != null) data.applyPreferences(saved);

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PreferenceScreen(
          data: data,
          stepIndex: 1,
          stepTotal: 2,
          editingProfile: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18, color: AppColors.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('내 취향'),
      ),
      body: StreamBuilder<UserPreferences?>(
        stream: PreferenceService().watch(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          final saved = snapshot.data;

          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: saved == null
                    ? const Text(
                        '아직 저장된 취향이 없어요.\n취향을 등록하면 코스를 만들 때 바로 추천받을 수 있어요.',
                        style: AppText.label,
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 2026-12-08: '1순위 한식(국물요리)', '2순위 일식', 직접 적은 음식
                          _PreferenceRow(label: '음식', values: FoodCatalog.displayList(saved.foodTypes)),
                          _PreferenceRow(
                            label: '자리 조건',
                            values: [
                              for (final v in saved.conditions) PlaceConditions.describeShown([v]),
                              // 카페 종류 (2026-12-08 자리 조건 카페 줄 옆으로 옮김). 상관없음이면 쓰지 않는다
                              if (saved.cafeKind != null) SurveyValues.cafeSlotLabel(saved.cafeKind),
                            ],
                          ),
                          _PreferenceRow(label: '활동', values: saved.activities),
                          _PreferenceRow(label: '우선순위', values: saved.priorities),
                          _PreferenceRow(
                            label: '예산',
                            values: [if (saved.budget != null) saved.budget!],
                          ),
                          _PreferenceRow(label: '피할 요소', values: saved.avoidFactors),
                          _PreferenceRow(
                            label: '못 먹는 음식',
                            values: [
                              // 고른 음식을 얼마나 피할지는 고른 칩에만 붙인다 (2026-12-07. 직접 적은 음식에는 쓰지 않는 답이라
                              // '고수, 매운 음식 · 주메뉴만 피하면 돼요, 오이'처럼 칩 바로 뒤에)
                              if (saved.dietaryRestrictions.isNotEmpty)
                                '${saved.dietaryRestrictions.join(', ')} · '
                                    '${saved.dietaryStrict ? OptionSets.dietaryStrictLevel : OptionSets.dietaryMainOnlyLevel}',
                              if (saved.dietaryNote.trim().isNotEmpty) saved.dietaryNote.trim(),
                            ],
                          ),
                        ],
                      ),
              ),
              const SizedBox(height: 20),
              PrimaryButton(
                label: saved == null ? '취향 등록하기' : '편집하기',
                onPressed: () => _edit(context, saved),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PreferenceRow extends StatelessWidget {
  final String label;
  final List<String> values;

  const _PreferenceRow({required this.label, required this.values});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: AppText.caption,
            ),
          ),
          Expanded(
            child: Text(
              values.isEmpty ? '없음' : values.join(', '),
              style: AppText.label.copyWith(
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
