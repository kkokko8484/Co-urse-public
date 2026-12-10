import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/group.dart';
import '../models/group_reservation.dart';
import '../services/group_service.dart';
import '../services/reservation_hint.dart';
import 'reservation_sheet.dart';

/// 예약 담당 저장 (테스트에서 바꿔 끼운다). 기본은 [GroupService].
abstract class ReservationStore {
  Future<ReservationClaim> claim(String sessionId, GroupStop stop, {required String nickname, bool takeOver = false});
  Future<bool> mark(String sessionId, GroupStop stop, {required bool done});
  Future<bool> release(String sessionId, GroupStop stop);
}

class GroupServiceReservationStore implements ReservationStore {
  GroupServiceReservationStore([GroupService? service]) : _service = service ?? GroupService();

  final GroupService _service;

  @override
  Future<ReservationClaim> claim(String sessionId, GroupStop stop, {required String nickname, bool takeOver = false}) =>
      _service.claimReservation(sessionId, stop, nickname: nickname, takeOver: takeOver);

  @override
  Future<bool> mark(String sessionId, GroupStop stop, {required bool done}) =>
      _service.markReservation(sessionId, stop, done: done);

  @override
  Future<bool> release(String sessionId, GroupStop stop) => _service.releaseReservation(sessionId, stop);
}

/// 확정된 모임 코스의 예약 필요한 곳 아래 한 줄 (2026-12-07, docs/specs/reservation.md 4절)
/// "아직 맡은 사람이 없어요 [내가 예약할게요]" → "내가 예약하기로 했어요 [예약 완료] [예약하러 가기] [그만두기]"
/// → "✓ 민수님이 예약했어요". 모두가 같은 모임 문서를 보고 있어서 바로 함께 바뀐다.
class GroupReservationRow extends StatefulWidget {
  final GroupSession session;
  final GroupStop stop;
  final ReservationHint hint;

  /// 나 (null이면 버튼 없이 누가 맡았는지만)
  final String? myUserId;

  /// 맡을 때 남길 내 이름
  final String myNickname;

  /// 테스트에서 바꿔 끼운다
  final ReservationStore? store;

  const GroupReservationRow({
    super.key,
    required this.session,
    required this.stop,
    required this.hint,
    required this.myUserId,
    required this.myNickname,
    this.store,
  });

  /// 예약 담당을 보여 줄 곳: 확정 코스에서 예약 필수·추천 표시가 있는 곳. 약속이 시작됐으면 없다.
  static List<(GroupStop, ReservationHint)> stopsOf(GroupSession session, DateTime now) {
    final winner = session.confirmedCandidate;
    if (session.status != GroupStatus.confirmed || winner == null || !session.meetingStart.isAfter(now)) {
      return const [];
    }
    return [
      for (final stop in winner.stops)
        if (ReservationHint.ofVerified(stop.verified) case final hint?) (stop, hint),
    ];
  }

  /// GroupStop.info("분류 · 주소")의 주소 (네이버 지도 검색에 동네를 붙인다)
  static String addressOf(GroupStop stop) {
    final at = stop.info.indexOf(' · ');
    return at < 0 ? '' : stop.info.substring(at + 3).trim();
  }

  @override
  State<GroupReservationRow> createState() => _GroupReservationRowState();
}

class _GroupReservationRowState extends State<GroupReservationRow> {
  late final ReservationStore _store = widget.store ?? GroupServiceReservationStore();
  bool _busy = false;

  GroupReservation? get _now => widget.session.reservationOf(widget.stop);

  bool get _canAct => (widget.myUserId ?? '').isNotEmpty;

  void _snack(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  /// 저장 하나를 돌리는 동안 버튼을 막고, 실패하면 한국어로 알린다
  Future<T?> _run<T>(Future<T> Function() action) async {
    if (_busy) return null;
    setState(() => _busy = true);
    try {
      return await action();
    } catch (e) {
      if (mounted) _snack(groupErrorMessage(e));
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSheet() => showReservationSheet(
        context,
        hint: widget.hint,
        name: widget.stop.name,
        address: GroupReservationRow.addressOf(widget.stop),
        placeUrl: widget.stop.placeUrl,
        lat: widget.stop.y,
        lng: widget.stop.x,
      );

  Future<void> _claim({bool takeOver = false}) async {
    final result = await _run(() => _store.claim(
          widget.session.id,
          widget.stop,
          nickname: widget.myNickname,
          takeOver: takeOver,
        ));
    if (!mounted || result == null) return;
    if (result == ReservationClaim.taken) {
      _snack('방금 다른 사람이 맡았어요.');
      return;
    }
    // 맡았으면 바로 예약하러 (네이버 지도·카카오맵·전화)
    await _openSheet();
  }

  Future<void> _takeOver(GroupReservation now) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('대신 예약할까요?'),
        content: Text('${now.nickname.isEmpty ? '참여자' : now.nickname}님이 예약하기로 했어요. '
            '연락이 안 되면 방장이 대신 맡을 수 있어요.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('취소')),
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('대신 할게요')),
        ],
      ),
    );
    if (ok == true && mounted) await _claim(takeOver: true);
  }

  Future<void> _mark(bool done) async {
    final ok = await _run(() => _store.mark(widget.session.id, widget.stop, done: done));
    if (!mounted || ok == null) return;
    if (!ok) {
      _snack('다른 사람이 맡은 예약이에요.');
    } else if (done) {
      _snack('예약했다고 표시했어요. 모두에게 보여요.');
    }
  }

  Future<void> _release() async {
    await _run(() => _store.release(widget.session.id, widget.stop));
  }

  ButtonStyle get _compact => const ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(0, 36)),
        padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: WidgetStatePropertyAll(
          TextStyle(fontFamily: AppText.fontFamily, fontSize: 14, fontWeight: FontWeight.w600),
        ),
      );

  Widget _filled(String label, VoidCallback onPressed) =>
      ElevatedButton(onPressed: _busy ? null : onPressed, style: _compact, child: Text(label));

  Widget _outlined(String label, VoidCallback onPressed) =>
      OutlinedButton(onPressed: _busy ? null : onPressed, style: _compact, child: Text(label));

  Widget _text(String label, VoidCallback onPressed) =>
      TextButton(onPressed: _busy ? null : onPressed, style: _compact, child: Text(label));

  @override
  Widget build(BuildContext context) {
    final now = _now;
    final mine = now != null && now.isMine(widget.myUserId);
    final host = widget.session.isHost(widget.myUserId);
    final status = now == null ? '아직 맡은 사람이 없어요' : now.statusText(widget.myUserId);
    final buttons = <Widget>[
      if (_canAct && now == null) _filled('내가 예약할게요', _claim),
      if (mine && !now.done) ...[
        _filled('예약 완료', () => _mark(true)),
        _outlined('예약하러 가기', _openSheet),
        _text('그만두기', _release),
      ],
      if (mine && now.done) _text('완료 취소', () => _mark(false)),
      if (_canAct && now != null && !mine && !now.done && host) _text('내가 대신 할게요', () => _takeOver(now)),
    ];

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 2, bottom: 8),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: now?.done == true ? AppColors.success : AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ReservationChip(hint: widget.hint, onTap: _openSheet),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  status,
                  style: AppText.caption.copyWith(
                    color: now?.done == true ? AppColors.success : AppColors.textPrimary,
                    fontWeight: now == null ? FontWeight.w400 : FontWeight.w600,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (buttons.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 4, children: buttons),
          ],
        ],
      ),
    );
  }
}
