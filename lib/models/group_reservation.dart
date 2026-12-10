import 'package:cloud_firestore/cloud_firestore.dart';

import '../utils/kst.dart';

/// 모임 코스에서 예약이 필요한 곳을 누가 맡았는지 (2026-12-07, docs/specs/reservation.md 4절)
///
/// group_sessions/{id}.reservations.{장소 키} = {userId, nickname, place, status: 'doing'|'done', at}
/// 장소 키는 GroupStop.reservationKey (카카오 장소 id, 없으면 'name_' + 이름).
/// 코스를 고쳐 그 장소가 빠지면 기록은 남지만 화면에 안 보인다. 같은 곳이 다시 들어오면 다시 보인다.
/// 예약 자체는 네이버 지도·카카오맵·전화로 하고, 여기는 "누가 하기로 했는지, 했는지"만 모두에게 보여 준다.
class GroupReservation {
  /// 맡은 사람
  final String userId;

  /// 맡은 사람 이름 (맡을 때의 모임 닉네임)
  final String nickname;

  /// 장소 이름 (푸시 문장에 쓴다)
  final String place;

  /// 예약을 마쳤으면 true, 하기로만 했으면 false
  final bool done;

  /// 맡거나 마친 시각
  final DateTime? at;

  const GroupReservation({
    required this.userId,
    required this.nickname,
    required this.place,
    this.done = false,
    this.at,
  });

  bool isMine(String? myUserId) => myUserId != null && myUserId.isNotEmpty && myUserId == userId;

  /// 모두에게 보이는 한 줄. 내가 맡았으면 '내가'
  String statusText(String? myUserId) {
    final who = isMine(myUserId) ? '내가' : '${nickname.isEmpty ? '참여자' : nickname}님이';
    return done ? '✓ $who 예약했어요' : '$who 예약하기로 했어요';
  }

  /// 저장할 값. 시각(at)은 저장하는 쪽이 서버 시각으로 넣는다.
  Map<String, dynamic> toMap() => {
        'userId': userId,
        'nickname': nickname,
        'place': place,
        'status': done ? 'done' : 'doing',
      };

  factory GroupReservation.fromMap(Map<String, dynamic> map) => GroupReservation(
        userId: (map['userId'] ?? '').toString(),
        nickname: (map['nickname'] ?? '').toString(),
        place: (map['place'] ?? '').toString(),
        done: map['status'] == 'done',
        at: map['at'] is Timestamp ? Kst.fromTimestamp(map['at'] as Timestamp) : null,
      );

  /// 모임 문서의 reservations 값 → 장소 키별 담당. 맡은 사람이 없는 값·이상한 값은 버린다.
  static Map<String, GroupReservation> mapOf(Object? raw) {
    if (raw is! Map) return const {};
    final result = <String, GroupReservation>{};
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value is! Map) continue;
      final reservation = GroupReservation.fromMap(Map<String, dynamic>.from(value));
      if (reservation.userId.isEmpty) continue;
      result[entry.key.toString()] = reservation;
    }
    return result;
  }
}

/// 예약 맡기 결과
enum ReservationClaim {
  /// 내가 맡았다
  ok,

  /// 그 사이 다른 사람이 맡았다
  taken,
}
