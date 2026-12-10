import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/group.dart';
import '../models/transport.dart';
import '../services/group_service.dart';
import 'weather_chip.dart';

/// 모임 대기실 맨 위 약속 정보 카드.
/// - 가장 먼저 볼 날짜를 제목처럼 크게, 시간은 그 아래. 장소·상황은 구분선 아래 작은 줄로.
/// - 취향 응답 마감은 배지로, 응답을 모으는 중에만 (마감 전이면 주황).
/// - 아래 응답 현황·초대 코드(회색 상자)와 구분되게 흰 바탕 + 테두리.
/// - [compact] (2026-12-08 '우리 코스' 대기실 가독성 C안): 날짜·시간 한 줄 + 장소·구성 한 줄 + 날씨 알약으로 접어 두고,
///   [자세히]를 누르면 원래 카드로 편다 ([접기]로 다시 접는다).
///   같은 날 취향 응답을 모으는 대기실도 접는다 (대기실 가독성 B안). 응답 마감은 아래 마감 상자에 있어서 편 카드에도 배지를 두지 않는다.
class MeetingInfoCard extends StatefulWidget {
  final GroupSession session;

  /// [수정]을 눌렀을 때. null이면 버튼을 숨긴다. (방장이 아니거나 확정·취소된 모임)
  final VoidCallback? onEdit;

  /// 접어서 보여 줄지 (모임 의견 받기 대기실)
  final bool compact;

  const MeetingInfoCard({super.key, required this.session, this.onEdit, this.compact = false});

  @override
  State<MeetingInfoCard> createState() => _MeetingInfoCardState();
}

class _MeetingInfoCardState extends State<MeetingInfoCard> {
  bool _open = false;

  GroupSession get session => widget.session;

  /// 날씨 (취소된 모임·16일보다 먼 약속·연결 문제면 보이지 않는다)
  Widget _weather({required bool compact, required EdgeInsetsGeometry padding}) => WeatherForWindow(
        lat: session.meetingLocation?.y,
        lng: session.meetingLocation?.x,
        window: (
          session.meetingStart,
          session.meetingStart.add(Duration(hours: session.durationHours)),
        ),
        padding: padding,
        compact: compact,
      );

  /// 방장이 고른 코스 구성과 이동 방법 (예: '식사 → 카페 (술집 대신) · 걸어서 20분 이내')
  String get _courseLine => '${GroupService.courseLabelFor(session)} · ${TransportLabels.summary(
        session.transportMode,
        walkMinutes: session.maxWalkMinutes,
        reach: session.reachRange,
      )}${session.startPlace == null ? '' : ' · ${session.startPlace!.name} 포함'}';

  @override
  Widget build(BuildContext context) {
    if (widget.compact && !_open) return _folded();
    return _full();
  }

  /// 접은 카드: "12월 8일 (화) 13:45 ~ 15:45  [자세히]" / "광화문 · 식사 → 활동 · 걸어서 10분 이내" / 날씨 알약
  Widget _folded() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 14),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${formatGroupDate(session.date)} ${formatGroupTimeRange(session.startTime, session.durationHours)}',
                  style: AppText.headline.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              _FoldButton(open: false, onPressed: () => setState(() => _open = true)),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              [session.meetingLocation?.displayName ?? '장소 미정', _courseLine].join(' · '),
              style: AppText.label,
            ),
          ),
          if (session.status != GroupStatus.cancelled)
            _weather(compact: true, padding: const EdgeInsets.only(top: 10)),
        ],
      ),
    );
  }

  Widget _full() {
    final onEdit = widget.onEdit;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // [수정]이 없을 때도 줄 높이가 같게 32로 고정
          SizedBox(
            height: 32,
            child: Row(
              children: [
                const Expanded(child: Text('약속 정보', style: AppText.caption)),
                if (widget.compact) _FoldButton(open: true, onPressed: () => setState(() => _open = false)),
                if (widget.compact && onEdit != null) const SizedBox(width: 6),
                if (onEdit != null) _EditButton(onPressed: onEdit),
              ],
            ),
          ),
          Text(formatGroupDate(session.date), style: AppText.title2),
          Text.rich(
            TextSpan(
              text: formatGroupTimeRange(session.startTime, session.durationHours),
              style: AppText.headline,
              children: [
                TextSpan(
                  text: ' · ${session.durationHours}시간',
                  style: AppText.headline.copyWith(
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          // 2026-12-07 약속 시간 날씨 (docs/specs/weather.md). 취소된 모임·16일보다 먼 약속·연결 문제면 보이지 않는다.
          if (session.status != GroupStatus.cancelled)
            _weather(compact: false, padding: const EdgeInsets.only(top: 10)),
          const Padding(
            padding: EdgeInsets.only(top: 14, bottom: 8),
            child: Divider(height: 1, thickness: 1, color: AppColors.divider),
          ),
          _InfoLine(
            icon: Icons.location_on_outlined,
            text: session.meetingLocation?.displayName ?? '장소 미정',
          ),
          // '기타'면 방장이 적은 말 (적은 말이 없으면 '기타' 그대로)
          if (session.situationLabel ?? session.situation case final situation?)
            _InfoLine(icon: Icons.celebration_outlined, text: situation),
          // 방장이 고른 코스 구성과 이동 방법 (참여자도 어떤 코스를 짜는지 알 수 있게)
          // 2026-11-25 사용 테스트 G9: 후보가 나온 뒤에는 실제로 짠 칸 순서 (예: "식사 → 카페 (술집 대신)")
          // 2026-12-05: 걷기만이면 '걸어서 20분 이내', 탈것이면 '자차 · 만나는 곳에서 20분 안'
          _InfoLine(icon: Icons.alt_route_rounded, text: _courseLine),
          // 2026-11-25 사용 테스트 G15: 취향 응답 마감은 응답을 모으는 중에만 (투표·확정 뒤에도 남아 있었다)
          // 접는 카드([compact])는 마감을 아래 마감 상자에서 보여 준다 (2026-12-08 대기실 가독성 B안)
          if (session.status == GroupStatus.collecting && !widget.compact) ...[
            const SizedBox(height: 12),
            _DeadlineBadge(session: session),
          ],
        ],
      ),
    );
  }
}

/// 접은 약속 정보의 [자세히 ▾] / 편 카드의 [접기 ▴]
class _FoldButton extends StatelessWidget {
  final bool open;
  final VoidCallback onPressed;

  const _FoldButton({required this.open, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: AppColors.textSecondary,
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(open ? '접기' : '자세히', style: AppText.caption.copyWith(fontWeight: FontWeight.w500)),
          Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
        ],
      ),
    );
  }
}

/// [수정] 버튼. 회색 글자만 있으면 버튼으로 보이지 않아서 테두리 + 연필 아이콘으로 둔다.
class _EditButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _EditButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.textPrimary,
        backgroundColor: AppColors.background,
        side: const BorderSide(color: AppColors.divider),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      // 글자 스타일은 Text에 준다. (버튼 textStyle로 주면 테마 글꼴이 빠진다)
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.edit_outlined, size: 15),
          const SizedBox(width: 4),
          Text(
            '수정',
            style: AppText.caption.copyWith(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// 취향 응답 마감 배지. 응답을 받는 중이고 마감 전이면 주황(지금 챙길 것), 아니면 회색.
class _DeadlineBadge extends StatelessWidget {
  final GroupSession session;

  const _DeadlineBadge({required this.session});

  @override
  Widget build(BuildContext context) {
    final deadline = session.deadline;
    final passed = session.isDeadlinePassed;
    final urgent = deadline != null && !passed && session.status == GroupStatus.collecting;
    final color = urgent ? AppColors.primaryDark : AppColors.textSecondary;
    final label = deadline == null
        ? '응답 마감 없음'
        : '취향 응답 마감${passed ? '됨' : ''} · ${formatDeadlineShort(deadline)}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: urgent ? AppColors.primarySoft : AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.hourglass_bottom, size: 15, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: AppText.caption.copyWith(color: color, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  final IconData icon;
  final String text;

  const _InfoLine({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppColors.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: AppText.label.copyWith(color: AppColors.textPrimary)),
          ),
        ],
      ),
    );
  }
}
