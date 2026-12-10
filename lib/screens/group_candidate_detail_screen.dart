import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/group.dart';
import '../models/models.dart';
import '../models/transport.dart';
import '../services/course_api_service.dart';
import '../services/ride_leg_service.dart';
import '../widgets/course_timeline.dart';
import '../widgets/primary_button.dart';
import 'login_required.dart';
import 'place_detail_screen.dart';

/// 모임 투표 후보(A/B/C) 하나를 자세히 보는 화면.
/// 혼자 추천의 '코스 확인' 화면처럼 장소별 사진·별점·도보 시간을 보여 주고,
/// 멤버별 만족도와 AI가 쓴 이유를 함께 보여 준다.
/// 아래 버튼은 '괜찮아요' 선택만 바꿔서 돌려준다 (제출은 목록의 [투표하기]).
class GroupCandidateDetailScreen extends StatefulWidget {
  final GroupSession session;
  final GroupCandidate candidate;
  final Map<String, String> nicknames;

  /// 이 후보를 '괜찮아요' 한 사람들의 닉네임
  final List<String> approvers;

  /// 지금 목록에서 이 후보를 골라 둔 상태인지
  final bool selected;

  /// 투표를 제출하는 중이면 false (선택을 바꿀 수 없다)
  final bool canSelect;

  /// 확정된 코스를 보는 중이면 true (투표 버튼 없이 보기만). 게스트도 여기서 코스를 본다.
  final bool confirmed;

  /// 보는 사람. 이 사람의 취향이 반영된 장소 카드에 '내 취향 반영 · 일식'을 보여 준다 (2026-12-03 새 규칙 ⑤)
  final String? myUserId;

  const GroupCandidateDetailScreen({
    super.key,
    required this.session,
    required this.candidate,
    required this.nicknames,
    required this.approvers,
    required this.selected,
    required this.canSelect,
    this.confirmed = false,
    this.myUserId,
  });

  @override
  State<GroupCandidateDetailScreen> createState() => _GroupCandidateDetailScreenState();
}

class _GroupCandidateDetailScreenState extends State<GroupCandidateDetailScreen> {
  late final List<CourseStop> _stops = [
    for (final s in widget.candidate.stops) courseStopOf(s),
  ];
  late List<WalkInfo?> _walks = WalkInfo.estimateAll(_stops);

  /// 구간마다(i → i+1) 탈것 구간인지 (2026-12-05 이동 수단: 방장이 고른 이동 방법이 탈것이고 걸어서 15분이 넘는 구간)
  late final List<bool> _rides = RideLegService.ridesOf(_stops, widget.session.transportMode, widget.session.walkLimit);

  @override
  void initState() {
    super.initState();
    _loadWalks();
  }

  Future<void> _loadWalks() async {
    // 탈것 구간은 걷지 않으니 TMAP을 부르지 않는다
    final routes = await WalkInfo.routeAll(_stops, _walks, skip: _rides);
    if (mounted) setState(() => _walks = routes);
  }

  /// 만족도 0~1 → ●●● / ●●○ / ●○○ (목록 카드와 같은 기준)
  static String _dots(double value) {
    final filled = value >= 0.9 ? 3 : value >= 0.5 ? 2 : 1;
    return '●' * filled + '○' * (3 - filled);
  }

  @override
  Widget build(BuildContext context) {
    final candidate = widget.candidate;
    // 장소 정보 화면의 맞춤 후기 요약은 모임 모두의 설문 답을 합쳐서 쓴다.
    final reviewContext = ReviewContext(
      situation: widget.session.situation,
      groupSessionId: widget.session.id,
    );
    final car = widget.session.transportMode == TransportMode.car && _stops.isNotEmpty && _stops.first.hasCoordinate;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(widget.confirmed ? '확정된 코스' : '${candidate.id} 코스'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 이 후보를 만든 기준 (AI가 짠 코스면 AI 맞춤도)
              if (candidate.criterion.isNotEmpty) ...[
                Text(
                  candidate.aiGenerated ? '${candidate.criterion} · AI 맞춤' : candidate.criterion,
                  style: AppText.caption.copyWith(color: AppColors.ai, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
              ],
              Text(candidate.title, style: AppText.title2),
              if (candidate.summary.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(candidate.summary, style: AppText.label),
              ],
              const SizedBox(height: 16),
              _MembersCard(
                candidate: candidate,
                nicknames: widget.nicknames,
                approvers: widget.approvers,
                dots: _dots,
              ),
              const SizedBox(height: 22),
              const Text('코스 순서', style: AppText.title3),
              const SizedBox(height: 14),
              // 자차 코스는 1번 근처 주차장에서 시작한다
              if (car) CarStartRow(first: _stops.first),
              for (var i = 0; i < _stops.length; i++) ...[
                CourseStopTile(
                  // 확인한 정보 줄(가격대·블로그 글 수 등)은 상황별 추천 코스 화면처럼 보여 주지 않는다 (2026-11-25)
                  index: i,
                  stop: _stops[i],
                  lineAbove: i > 0 || car,
                  isLast: i == _stops.length - 1,
                  cardFooter: MyTasteLine.at(candidate.stops, i, widget.myUserId),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => PlaceDetailScreen(
                        stop: _stops[i],
                        index: i,
                        reviewContext: reviewContext,
                      ),
                    ),
                  ),
                ),
                if (i < _stops.length - 1)
                  if (i < _rides.length && _rides[i])
                    RideRow(
                      mode: widget.session.transportMode,
                      from: _stops[i],
                      to: _stops[i + 1],
                      toNumber: i + 2,
                      departAt: RideLegService.departAt(widget.session.date, _stops[i].timeRange),
                      carStart: car ? _stops.first : null,
                    )
                  else
                    WalkRow(
                      walk: i < _walks.length ? _walks[i] : null,
                      limit: widget.session.walkLimit,
                      note: car && i == _rides.indexOf(false) ? '차는 주차장에 두고 걸어요' : '',
                    ),
              ],
            ],
          ),
        ),
      ),
      // 확정된 코스는 투표할 게 없다. 게스트에게는 일정 저장 안내만.
      // (의견 받기 코스는 이 화면을 쓰지 않고 대기실에서 장소마다 카드로 본다, group_opinion_section.dart)
      bottomNavigationBar: widget.confirmed
          ? (isMemberLoggedIn
              ? null
              : const SafeArea(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: Text(
                      '회원가입하면 내 일정에 저장하고 도보 안내도 받을 수 있어요',
                      textAlign: TextAlign.center,
                      style: AppText.caption,
                    ),
                  ),
                ))
          : SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              widget.selected
                  ? PrimaryButton(
                      label: '괜찮아요 선택 취소',
                      outlined: true,
                      onPressed: widget.canSelect ? () => Navigator.of(context).pop(false) : null,
                    )
                  : PrimaryButton(
                      label: '이 코스 괜찮아요',
                      onPressed: widget.canSelect ? () => Navigator.of(context).pop(true) : null,
                    ),
              const SizedBox(height: 6),
              const Text(
                '고른 뒤 목록에서 [투표하기]를 눌러야 제출돼요',
                style: AppText.small,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 멤버별 만족도 + AI가 쓴 이유 + '괜찮아요' 한 사람
class _MembersCard extends StatelessWidget {
  final GroupCandidate candidate;
  final Map<String, String> nicknames;
  final List<String> approvers;
  final String Function(double) dots;

  const _MembersCard({
    required this.candidate,
    required this.nicknames,
    required this.approvers,
    required this.dots,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '우리에게 맞는 정도',
            style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 8),
          // 2026-11-24 버그 점검 L8: 확정 뒤 다 같이 고친 코스는 처음 코스 기준인 만족도·AI 이유를 지운다
          if (candidate.satisfaction.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                '다 같이 고친 코스라 친구별로 맞는 정도는 보여 주지 않아요',
                style: AppText.caption.copyWith(color: AppColors.textSecondary),
              ),
            ),
          for (final entry in candidate.satisfaction.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 64,
                    child: Text(
                      nicknames[entry.key] ?? '참여자',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                    ),
                  ),
                  Text(
                    dots(entry.value),
                    style: AppText.caption.copyWith(color: AppColors.primaryDark),
                  ),
                  if ((candidate.reasons[entry.key] ?? '').isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        candidate.reasons[entry.key]!,
                        style: AppText.caption.copyWith(color: AppColors.ai),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (approvers.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '괜찮아요 ${approvers.length}명 · ${approvers.join(', ')}',
              style: AppText.caption.copyWith(
                fontWeight: FontWeight.w600,
                color: AppColors.primaryDark,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 모임 코스의 장소 한 곳을 앱 코스 카드([CourseStopTile])에 넣을 모양으로
/// (이 화면과 대기실 의견 받기가 같이 쓴다)
CourseStop courseStopOf(GroupStop s) {
  final kind = CourseApiService.stopKinds[s.category];
  return CourseStop(
    category: s.category,
    timeRange: s.timeRange,
    name: s.name,
    info: s.info,
    icon: kind?.$2 ?? Icons.place,
    color: kind?.$3 ?? AppColors.primary,
    x: s.x,
    y: s.y,
    placeUrl: s.placeUrl,
    // AI가 이 코스의 기준에 맞춰 쓴 추천 이유 (예전 후보는 빈 문자열)
    reason: s.reason,
    // 확인한 정보 줄은 보여 주지 않지만(57ffbd2), 그 안의 자리 조건 근거("단체석 있다는 후기 …")는 카드에 보인다
    verified: s.verified,
  );
}

/// 장소 카드 안의 '내 취향 반영 · 일식' 한 줄 (2026-12-03 새 규칙 ⑤).
/// 보는 사람의 설문 답과 맞는 곳에만, 보는 사람 것만 보인다 (다른 친구 이름·표시는 안 보인다).
/// 내가 고른 곳이라는 뜻이 아니라 추천 이유일 뿐이라, 다른 친구도 이 칸을 바꾸자고 할 수 있다.
class MyTasteLine extends StatelessWidget {
  final List<String> marks;

  const MyTasteLine(this.marks, {super.key});

  /// [stops]의 [i]번째 장소에 반영된 [userId]의 취향 줄 (없으면 null)
  static MyTasteLine? at(List<GroupStop> stops, int i, String? userId) {
    if (userId == null || i >= stops.length) return null;
    final marks = stops[i].tasteMarks[userId] ?? const <String>[];
    return marks.isEmpty ? null : MyTasteLine(marks);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: Icon(Icons.person_outline_rounded, size: 15, color: AppColors.textSecondary),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '내 취향 반영 · ${marks.join(' · ')}',
            style: AppText.caption.copyWith(color: AppColors.textPrimary),
          ),
        ),
      ],
    );
  }
}
