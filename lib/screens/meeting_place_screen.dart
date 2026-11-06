import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../models/models.dart';
import '../services/course_api_service.dart';
import '../services/location_service.dart';
import '../widgets/primary_button.dart';
import '../widgets/step_scaffold.dart';
import 'group_create_screen.dart';
import 'location_search_screen.dart';
import 'login_required.dart';
import 'who_with_screen.dart';

/// 두 흐름 공통 두 번째 단계: 어디서 만나요?
/// 홈 상단 기준 위치가 미리 선택되어 있어서 대부분 버튼 한 번으로 넘어간다.
class MeetingPlaceScreen extends StatefulWidget {
  final CourseFlowData data;
  final int stepIndex;
  final int stepTotal;

  const MeetingPlaceScreen({
    super.key,
    required this.data,
    required this.stepIndex,
    required this.stepTotal,
  });

  @override
  State<MeetingPlaceScreen> createState() => _MeetingPlaceScreenState();
}

class _MeetingPlaceScreenState extends State<MeetingPlaceScreen> {
  SelectedLocation? _location;

  @override
  void initState() {
    super.initState();
    _location = widget.data.meetingLocation ??
        CourseApiServiceLocation.selectedLocation;
  }

  Future<void> _searchOtherPlace() async {
    final result = await Navigator.of(context).push<SelectedLocation>(
      MaterialPageRoute(
        builder: (_) => const LocationSearchScreen(),
      ),
    );

    if (result != null && mounted) {
      setState(() => _location = result);
      // 홈·탐색에 정해진 위치가 없으면("어디에서 만날까요?") 여기서 고른 곳을 기준 위치로도 쓴다.
      // 이미 정해진 위치가 있으면 이번 약속 장소만 바꾸고 기준 위치는 그대로 둔다.
      if (!CourseApiServiceLocation.hasLocation) {
        CourseApiServiceLocation.setLocation(result);
        // 로그인 안 된 상태의 위치는 다음 실행 때까지 남기지 않는다.
        if (isMemberLoggedIn) LocationService().saveLocation(result);
      }
    }
  }

  void _next() {
    widget.data.meetingLocation = _location;

    final nextStep = widget.stepIndex + 1;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => widget.data.mode == FlowMode.solo
            ? WhoWithScreen(
                data: widget.data,
                stepIndex: nextStep,
                stepTotal: widget.stepTotal,
              )
            : GroupCreateScreen(
                data: widget.data,
                stepIndex: nextStep,
                stepTotal: widget.stepTotal,
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final location = _location;

    return StepScaffold(
      title: '약속 정보',
      stepIndex: widget.stepIndex,
      stepTotal: widget.stepTotal,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          const Text(
            '어디서 만나요?',
            style: AppText.title1,
          ),
          const SizedBox(height: 6),
          const Text(
            '만날 장소 주변으로 코스를 찾아드려요!',
            style: AppText.label,
          ),
          const SizedBox(height: 20),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.location_on,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: location == null
                      ? Text(
                          '아직 위치가 설정되지 않았어요',
                          style: AppText.bodyStrong.copyWith(color: AppColors.textSecondary),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              location.displayName,
                              style: AppText.headline,
                            ),
                            if (location.address.isNotEmpty &&
                                location.address != location.displayName) ...[
                              const SizedBox(height: 4),
                              Text(
                                location.address,
                                style: AppText.label,
                              ),
                            ],
                          ],
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _searchOtherPlace,
              child: Text(
                location == null ? '장소 선택하기 >' : '다른 장소 선택 >',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
      bottomButton: PrimaryButton(
        label: '여기서 만나요',
        onPressed: location == null ? null : _next,
      ),
    );
  }
}
