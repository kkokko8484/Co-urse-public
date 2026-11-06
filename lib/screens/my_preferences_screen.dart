import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../models/models.dart';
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
                          _PreferenceRow(label: '음식', values: saved.foodTypes),
                          _PreferenceRow(label: '분위기', values: saved.moods),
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
                              ...saved.dietaryRestrictions,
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
