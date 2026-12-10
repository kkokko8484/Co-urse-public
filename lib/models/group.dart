import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'group_opinion.dart';
import 'group_reservation.dart';
import 'models.dart';
import 'transport.dart';
import '../data/survey_values.dart';
import '../services/restore_codec.dart';
import '../utils/kst.dart';

/// 모임 진행 상태 (docs/specs/group_recommend.md)
/// generating은 후보를 만드는 동안 다른 참여자의 앱이 중복 생성하지 않도록 거는 잠금 상태다.
/// cancelled는 강제 마감까지 아무도 응답하지 않아 취소된 모임이다.
enum GroupStatus { collecting, generating, voting, confirmed, cancelled }

/// 방장 설정과 상관없이 설문을 강제로 마감하는 시각: 약속 1시간 30분 전
/// 2026-11-24 버그 점검 H6: [since](약속 시각을 정한 때)를 주면, 약속이 가까워도 정한 뒤 응답 받을 시간을 남긴다.
/// 최대 15분이고, 투표 강제 마감(약속 30분 전)까지 남은 시간의 절반을 넘지 않는다. (투표할 시간도 남겨야 해서)
/// 예: 19:00에 20:00 약속 → 19:15 / 19:20에 20:00 약속 → 19:25 / 18:00에 21:00 약속 → 19:30(평소대로)
DateTime surveyCutoffFor(DateTime meetingStart, {DateTime? since}) {
  final normal = meetingStart.subtract(const Duration(minutes: 90));
  if (since == null) return normal;
  final room = voteCutoffFor(meetingStart).difference(since);
  if (room <= Duration.zero) return normal;
  final half = room ~/ 2;
  final window = half < GroupSession.minSurveyWindow ? half : GroupSession.minSurveyWindow;
  final earliest = since.add(window);
  return normal.isBefore(earliest) ? earliest : normal;
}

/// 방장 설정과 상관없이 투표를 강제로 마감하는 시각: 약속 30분 전
DateTime voteCutoffFor(DateTime meetingStart) =>
    meetingStart.subtract(const Duration(minutes: 30));

/// 2026-12-09 약속이 가까운 모임: 약속까지 [GroupSession.minLeadTime](40분)이 안 남았을 때([since]에) 정한 모임은
/// 보통 흐름(응답 → 의견 → 약속 10분 전 확정)이 들어가지 않아서, 마감을 약속 시각 대신 '정한 때 + 40분'에 맞춰 잰다
/// (40분 남은 약속과 같은 마감, 약속 시각을 최대 10분 넘긴다). 40분 넘게 남았거나 [since]가 없으면 약속 시각 그대로.
/// 30분도 안 남은 번개 모임([isFlashMeeting])은 마감 시각 없이 방장이 마친다.
DateTime deadlineAnchorFor(DateTime meetingStart, {DateTime? since}) {
  if (since == null) return meetingStart;
  final earliest = since.add(GroupSession.minLeadTime);
  return meetingStart.isBefore(earliest) ? earliest : meetingStart;
}

/// 2026-12-09 번개 모임: 약속까지 [GroupSession.flashLeadTime](30분)이 안 남았을 때([since]에) 정한 모임.
/// 미리 코스를 안 짜고 이미 모인 사람들도 쓸 수 있게, 마감 시각 없이 모두 응답하거나 방장이 [마치기]를 누르면 넘어간다.
bool isFlashMeeting(DateTime meetingStart, {DateTime? since}) =>
    since != null && meetingStart.isBefore(since.add(GroupSession.flashLeadTime));

/// 투표에서 '다 별로예요'를 나타내는 값 (votes가 [voteNone] 하나뿐)
const String voteNone = 'none';

/// 후보 코스 안의 장소 하나
class GroupStop {
  final String category; // 식사 / 카페 / 활동 / 술집 (카페 칸의 디저트 가게는 디저트)
  final String timeRange;
  final String name;
  final String info;
  final String placeId;
  final String placeUrl;
  final double? x;
  final double? y;

  /// 식당이면 어떤 음식 취향으로 찾은 곳인지 (만족도 계산·설명용)
  final String? foodType;

  /// 검증 정보 한 줄 (예: "평점 4.5(300) · 최근 3개월 블로그 12개"). 모르면 빈 문자열
  final String verified;

  /// AI가 쓴 이 장소 추천 이유 (없으면 빈 문자열)
  final String reason;

  /// 사람마다 이 장소에 반영된 취향 (userId → 예: ['일식'], ['놀이', '단체석']). 카드에 '내 취향 반영 · 일식'으로
  /// 그 사람에게만 보인다 (2026-12-03 새 규칙 ⑤). 맞는 것만 담고 못 먹는 것·피할 것은 담지 않는다.
  /// 그 칸의 주인이라는 뜻이 아니다: 다른 친구가 바꾸자고 해도 막지 않는다. 예전 후보는 비어 있다.
  final Map<String, List<String>> tasteMarks;

  const GroupStop({
    required this.category,
    required this.timeRange,
    required this.name,
    required this.info,
    required this.placeId,
    required this.placeUrl,
    this.x,
    this.y,
    this.foodType,
    this.verified = '',
    this.reason = '',
    this.tasteMarks = const {},
  });

  /// 예약 담당을 적는 키 (GroupSession.reservations). 카카오 장소 id, 없으면 이름으로.
  String get reservationKey => placeId.isNotEmpty ? placeId : 'name_$name';

  Map<String, dynamic> toMap() => {
        'category': category,
        'timeRange': timeRange,
        'name': name,
        'info': info,
        'placeId': placeId,
        'placeUrl': placeUrl,
        'x': x,
        'y': y,
        'foodType': foodType,
        'verified': verified,
        'reason': reason,
        if (tasteMarks.isNotEmpty) 'tasteMarks': tasteMarks,
      };

  /// 시간대만 바꾼 같은 장소 (수정안을 합친 뒤 시간을 다시 나눌 때)
  GroupStop withTime(String timeRange) => GroupStop(
        category: category,
        timeRange: timeRange,
        name: name,
        info: info,
        placeId: placeId,
        placeUrl: placeUrl,
        x: x,
        y: y,
        foodType: foodType,
        verified: verified,
        reason: reason,
        tasteMarks: tasteMarks,
      );

  /// 카드에 보이는 한 줄(AI가 요약한 장소 소개)만 바꾼 같은 장소 (2026-12-10)
  GroupStop withReason(String reason) => GroupStop(
        category: category,
        timeRange: timeRange,
        name: name,
        info: info,
        placeId: placeId,
        placeUrl: placeUrl,
        x: x,
        y: y,
        foodType: foodType,
        verified: verified,
        reason: reason,
        tasteMarks: tasteMarks,
      );

  /// 취향 표시만 바꾼 같은 장소
  GroupStop withTasteMarks(Map<String, List<String>> marks) => GroupStop(
        category: category,
        timeRange: timeRange,
        name: name,
        info: info,
        placeId: placeId,
        placeUrl: placeUrl,
        x: x,
        y: y,
        foodType: foodType,
        verified: verified,
        reason: reason,
        tasteMarks: marks,
      );

  factory GroupStop.fromMap(Map<String, dynamic> map) {
    final rawMarks = map['tasteMarks'];
    return GroupStop(
      category: (map['category'] ?? '').toString(),
      timeRange: (map['timeRange'] ?? '').toString(),
      name: (map['name'] ?? '').toString(),
      info: (map['info'] ?? '').toString(),
      placeId: (map['placeId'] ?? '').toString(),
      placeUrl: (map['placeUrl'] ?? '').toString(),
      x: (map['x'] as num?)?.toDouble(),
      y: (map['y'] as num?)?.toDouble(),
      foodType: map['foodType']?.toString(),
      verified: (map['verified'] ?? '').toString(),
      reason: (map['reason'] ?? '').toString(),
      tasteMarks: {
        if (rawMarks is Map)
          for (final e in rawMarks.entries)
            if (e.value is List)
              e.key.toString(): [
                for (final v in e.value as List)
                  if (v.toString().trim().isNotEmpty) v.toString(),
              ],
      },
    );
  }
}

/// 투표 후보 코스 (group_sessions.candidates)
class GroupCandidate {
  final String id; // A / B / C
  final String title;
  final List<GroupStop> stops;

  /// 멤버별 만족도 0~1 (userId → 점수)
  final Map<String, double> satisfaction;

  /// 알고리즘 점수 (동점 처리에 사용)
  final double score;

  /// 장소 사이 도보 이동 시간 합계(분, 직선거리 기준 추정)
  final int walkMinutes;

  /// AI가 쓴 한 줄 소개와 멤버별 이유 (userId → 이유). AI가 실패하면 비어 있다.
  final String summary;
  final Map<String, String> reasons;

  /// 이 후보를 만든 기준 이름표 (모두의 취향 / 주인공·상황 맞춤 / 요즘 인기). 예전 후보는 빈 문자열
  final String criterion;

  /// AI가 기획하고 고른 코스인지 (AI가 실패해 점수 계산으로 만든 코스는 false)
  final bool aiGenerated;

  /// 방장이 고른 구성과 달라진 이유 (예: "술자리를 피하고 싶은 친구가 있어서 술집 대신 카페로 짰어요").
  /// 누가 그랬는지는 밝히지 않는다. 모든 후보에 같고, 투표 화면 위에 한 번 보인다. 없으면 빈 문자열
  final String notice;

  /// 이 후보에서만 빠진 칸 안내 (예: "근처에 그 시간에 갈 만한 활동이 없어서 빼고 짰어요").
  /// 후보 카드마다 보인다. 없으면 빈 문자열
  final String slotNote;

  /// 이 후보에서 누군가의 피하고 싶은 것·못 먹는 음식과 부딪히는 곳 (예: "시끄러운 곳을 피하고 싶은 친구가 있어요 · 짱오락실").
  /// 누가 그런지는 밝히지 않는다. 후보 카드마다 보인다. (2026-11-25 사용 테스트 G4·G5)
  final List<String> cautions;

  const GroupCandidate({
    required this.id,
    required this.title,
    required this.stops,
    required this.satisfaction,
    required this.score,
    required this.walkMinutes,
    this.summary = '',
    this.reasons = const {},
    this.criterion = '',
    this.aiGenerated = false,
    this.notice = '',
    this.slotNote = '',
    this.cautions = const [],
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'stops': stops.map((s) => s.toMap()).toList(),
        'satisfaction': satisfaction,
        'score': score,
        'walkMinutes': walkMinutes,
        'summary': summary,
        'reasons': reasons,
        'criterion': criterion,
        'aiGenerated': aiGenerated,
        'notice': notice,
        'slotNote': slotNote,
        'cautions': cautions,
      };

  factory GroupCandidate.fromMap(Map<String, dynamic> map) => GroupCandidate(
        id: (map['id'] ?? '').toString(),
        title: (map['title'] ?? '').toString(),
        stops: (map['stops'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(GroupStop.fromMap)
            .toList(),
        satisfaction: (map['satisfaction'] as Map<String, dynamic>? ?? {})
            .map((key, value) => MapEntry(key, (value as num).toDouble())),
        score: (map['score'] as num?)?.toDouble() ?? 0,
        walkMinutes: (map['walkMinutes'] as num?)?.toInt() ?? 0,
        summary: (map['summary'] ?? '').toString(),
        reasons: (map['reasons'] as Map<String, dynamic>? ?? {})
            .map((key, value) => MapEntry(key, value.toString())),
        criterion: (map['criterion'] ?? '').toString(),
        aiGenerated: map['aiGenerated'] == true,
        notice: (map['notice'] ?? '').toString(),
        slotNote: (map['slotNote'] ?? '').toString(),
        cautions: [
          for (final c in (map['cautions'] as List<dynamic>? ?? const []))
            if (c.toString().trim().isNotEmpty) c.toString(),
        ],
      );

  /// 같은 후보에 [notice]만 바꾼 것
  GroupCandidate withNotice(String notice) => copyWith(notice: notice);

  /// 일부만 바꾼 것
  GroupCandidate copyWith({
    String? title,
    String? summary,
    Map<String, String>? reasons,
    String? notice,
    List<String>? cautions,
    List<GroupStop>? stops,
  }) =>
      GroupCandidate(
        id: id,
        title: title ?? this.title,
        stops: stops ?? this.stops,
        satisfaction: satisfaction,
        score: score,
        walkMinutes: walkMinutes,
        summary: summary ?? this.summary,
        reasons: reasons ?? this.reasons,
        criterion: criterion,
        aiGenerated: aiGenerated,
        notice: notice ?? this.notice,
        slotNote: slotNote,
        cautions: cautions ?? this.cautions,
      );
}

/// 확정 코스 수정 요청 상태: 찬반 모으는 중 / 통과(다른 요청이 정해지면 함께 반영) / 반영됨 / 빠짐 / 올린 사람이 취소
enum CourseEditStatus { open, accepted, applied, rejected, cancelled }

/// 확정 코스 수정 요청 (group_sessions.editProposals). 그 사람이 고친 코스 전체를 담는다.
/// 요청마다 따로 찬반한다. 올린 사람은 자동으로 찬성. 찬성이 참여자 과반이면 통과, 과반이 불가능해지면 빠짐.
/// 모든 요청이 정해지면 통과한 요청만 합쳐서 반영한다. (docs/specs/group_recommend.md 7번)
class CourseEditProposal {
  final String id;
  final String byUserId;
  final String byNickname;

  /// 무엇이 바뀌는지 한 줄씩 (예: "카페: 스타벅스 → 블루보틀", "활동 빼기")
  final List<String> changes;

  /// 반영되면 이렇게 바뀌는 코스 (시간까지 다시 나눈 것)
  final String title;
  final List<GroupStop> stops;

  /// 이 요청의 기준 코스 번호. 다른 수정이 반영되면 남은 요청은 새 코스 위에 다시 얹고 이 번호도 바꾼다.
  final int baseVersion;

  /// 2026-11-24 버그 점검 H8: 이 요청의 기준 코스 (편집을 연 때의 코스, 다시 얹으면 그때의 코스).
  /// 요청은 이 코스에서 바꾼 칸만 반영한다. 예전 요청은 비어 있다 (그때의 지금 코스와 비교).
  final List<GroupStop> baseStops;

  final List<String> approvals;
  final List<String> rejections;
  final CourseEditStatus status;
  final DateTime createdAt;

  /// 빠진 이유 (예: "그사이 카페가 바뀌어 빠졌어요"). 없으면 빈 글자
  final String note;

  const CourseEditProposal({
    required this.id,
    required this.byUserId,
    required this.byNickname,
    required this.changes,
    required this.title,
    required this.stops,
    required this.baseVersion,
    required this.approvals,
    required this.rejections,
    required this.status,
    required this.createdAt,
    this.baseStops = const [],
    this.note = '',
  });

  /// 참여자 [memberCount]명 중 과반 찬성이 필요한 수 (이만큼 찬성하면 마감 전이라도 바로 통과)
  static int needed(int memberCount) => memberCount ~/ 2 + 1;

  /// 마감 때 통과하는지: 반대가 찬성보다 많지 않아야(같으면 빠짐) 한다 (2026-11-26, 올린 사람은 찬성에 들어 있다)
  bool get passesAtDeadline => approvals.length > rejections.length;

  /// 마감 전이라도 더는 통과할 수 없는지: 아직 안 낸 사람이 모두 찬성해도 반대보다 많아질 수 없음 (절반 이상 반대)
  static bool cannotPass({required int rejections, required int memberCount}) => memberCount - rejections <= rejections;

  bool approvedBy(String? uid) => uid != null && approvals.contains(uid);
  bool rejectedBy(String? uid) => uid != null && rejections.contains(uid);

  /// 아직 이번 수정에 들어갈 수 있는 요청 (찬반 중이거나 통과)
  bool get isActive => status == CourseEditStatus.open || status == CourseEditStatus.accepted;

  /// [uid]의 찬성(true)·반대(false). 같은 쪽을 다시 누르면 취소된다.
  CourseEditProposal withVote(String uid, {required bool approve}) {
    final already = approve ? approvedBy(uid) : rejectedBy(uid);
    final approvals = this.approvals.where((u) => u != uid).toList();
    final rejections = this.rejections.where((u) => u != uid).toList();
    if (!already) (approve ? approvals : rejections).add(uid);
    return copyWith(approvals: approvals, rejections: rejections);
  }

  CourseEditProposal copyWith({
    List<String>? approvals,
    List<String>? rejections,
    CourseEditStatus? status,
    List<String>? changes,
    List<GroupStop>? stops,
    List<GroupStop>? baseStops,
    int? baseVersion,
    String? note,
  }) =>
      CourseEditProposal(
        id: id,
        byUserId: byUserId,
        byNickname: byNickname,
        changes: changes ?? this.changes,
        title: title,
        stops: stops ?? this.stops,
        baseVersion: baseVersion ?? this.baseVersion,
        baseStops: baseStops ?? this.baseStops,
        approvals: approvals ?? this.approvals,
        rejections: rejections ?? this.rejections,
        status: status ?? this.status,
        createdAt: createdAt,
        note: note ?? this.note,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'byUserId': byUserId,
        'byNickname': byNickname,
        'changes': changes,
        'title': title,
        'stops': stops.map((s) => s.toMap()).toList(),
        'baseVersion': baseVersion,
        'baseStops': baseStops.map((s) => s.toMap()).toList(),
        'approvals': approvals,
        'rejections': rejections,
        'status': status.name,
        'createdAt': Kst.timestamp(createdAt),
        'note': note,
      };

  factory CourseEditProposal.fromMap(Map<String, dynamic> map) {
    List<String> strings(dynamic v) => (v as List<dynamic>? ?? []).map((e) => e.toString()).toList();
    List<GroupStop> stops(dynamic v) =>
        (v as List<dynamic>? ?? []).whereType<Map<String, dynamic>>().map(GroupStop.fromMap).toList();
    return CourseEditProposal(
      id: (map['id'] ?? '').toString(),
      byUserId: (map['byUserId'] ?? '').toString(),
      byNickname: (map['byNickname'] ?? '참여자').toString(),
      changes: strings(map['changes']),
      title: (map['title'] ?? '').toString(),
      stops: stops(map['stops']),
      baseVersion: (map['baseVersion'] as num?)?.toInt() ?? 0,
      // 예전 요청에는 없다 (빈 목록)
      baseStops: stops(map['baseStops']),
      approvals: strings(map['approvals']),
      rejections: strings(map['rejections']),
      status: CourseEditStatus.values.firstWhere(
        (s) => s.name == map['status'],
        orElse: () => CourseEditStatus.open,
      ),
      createdAt: map['createdAt'] is Timestamp ? Kst.fromTimestamp(map['createdAt'] as Timestamp) : Kst.now(),
      note: (map['note'] ?? '').toString(),
    );
  }
}

/// 친구들과 함께 만드는 모임 (Firestore group_sessions/{id})
class GroupSession {
  final String id;
  final String hostId;
  final String title;
  final GroupStatus status;
  final String? situation;

  /// 방장이 '기타' 상황을 고르고 적은 말 (예: "동호회 정모"). 없으면 빈 글자.
  /// 2026-12-03 상황 목록을 바꾸기 전에 만든 생일·기념일 모임은 '축하할 날'이 되고 이 칸에 '생일'·'기념일'이 남는다.
  final String situationNote;

  /// 화면·AI에 쓸 상황 ('기타'면 적은 말, 적은 말이 없으면 null). 다른 상황에 적은 말이 있으면 괄호로 (예: "축하할 날 (생일)")
  String? get situationLabel {
    final note = situationNote.trim();
    if (situation == '기타') return note.isEmpty ? null : note;
    if (situation != null && note.isNotEmpty) return '$situation ($note)';
    return situation;
  }

  final DateTime date;
  final TimeOfDay startTime;
  final int durationHours;
  final SelectedLocation? meetingLocation;

  /// 탐색 '이 장소로 코스 짜기'로 고른 가게 (모임 코스 1번에 꼭 넣는다, 2026-12-10). 없으면 null
  final StartPlace? startPlace;

  /// 방장이 고른 코스 구성 (식사·카페·활동·술집 중 최대 3곳, 누른 순서). 비어 있으면 식사 → 카페 → 활동
  final List<String> courseSlots;

  /// 방장이 고른 카페 종류: '동네'(개인 카페) / '프랜차이즈'. null이면 상관없음 (2026-12-03: 커피·디저트에서 바꿈)
  final String? cafeKind;

  /// 방장이 정한 장소 사이 최대 도보 시간(분): 10 / 15 / 20. 기본 20 (걷기만일 때)
  final int maxWalkMinutes;

  /// 방장이 만나는 곳 화면에서 고른 이동 방법 (2026-12-05). 예전 모임은 걷기만
  final TransportMode transportMode;

  /// 탈것일 때 '어디까지 갈까요?' (만나는 곳에서 20분 / 30분 안)
  final ReachRange reachRange;

  /// 걷는 구간이 지킬 시간(분). 탈것이면 걸어서 15분 안만 걷고, 그보다 먼 구간은 탈것으로 잇는다.
  int get walkLimit => transportMode.usesRide ? TransportRules.walkLimit() : maxWalkMinutes;

  /// 설문 마감 (방장이 정함, 카톡 투표처럼 끌 수도 있다. null이면 마감 없음)
  final DateTime? deadline;
  final String inviteCode;

  /// 주인공 (생일 등). 취향이 2배로 반영된다. (선택)
  final String? honoreeId;

  /// 예상 인원 (방장 포함). 이만큼 모여 응답해야 자동으로 후보를 만든다.
  /// 제한이 아니라 목표라서 더 들어와도 된다.
  final int expectedCount;

  /// 투표: 몇 번째 후보 묶음인지('다 별로예요'로 다시 만들면 1 증가), 마감, 후보
  final int round;
  final DateTime? voteDeadline;

  /// 방장이 투표 마감을 켰는지 (꺼 두면 모두 투표했을 때 바로 확정)
  final bool voteDeadlineEnabled;
  final List<GroupCandidate> candidates;

  /// '다 별로예요'로 빠진 장소들 (다음 후보에서 제외)
  final List<String> excludedPlaceIds;

  /// 확정 결과
  final String? confirmedCandidateId;
  final String? courseId;

  /// 동점이었을 때 어떤 기준으로 정했는지 (예: "같은 표라서, 아무도 크게 아쉽지 않은 B로 정했어요")
  final String? confirmReason;

  /// 후보 만들기를 시작한 시각 (만드는 중 화면의 진행 단계에 쓴다)
  final DateTime? generatingAt;

  /// 2026-11-24 버그 점검 M20: 후보를 만드는 앱이 '아직 만드는 중'이라고 마지막으로 남긴 시각 (30초마다).
  /// 이게 [generatingStaleAfter] 넘게 멈추면 다른 앱이 이어받는다. 예전 모임은 없어서 [generatingAt]을 본다.
  final DateTime? generatingBeat;

  /// 2026-12-10: 후보 만들기가 실패해 응답 받는 중으로 되돌린 시각. 바로 다른 앱이 다시 만들면
  /// 만드는 중 화면이 0%부터 한 번 더 나왔다 (웹 사용 테스트 '이 화면이 두 번씩 나와요'). [retryingGenerate] 참고
  final DateTime? generateFailedAt;

  /// 약속 시각을 정한 때 (모임을 만든 때, 방장이 약속 시각을 바꾸면 그때). 예전 모임은 createdAt.
  /// 약속이 가까운 모임의 설문 강제 마감을 계산한다 (H6). 모르면 null
  final DateTime? scheduleSetAt;

  /// 확정 코스 수정 제안 (공동 편집). 찬성 과반이면 모두의 코스에 반영된다.
  final List<CourseEditProposal> editProposals;

  /// 확정 코스가 몇 번 바뀌었는지 (반영할 때마다 1 증가, 일정은 가장 큰 번호의 장소만 읽는다)
  final int courseVersion;

  /// 이번 수정 요청 찬반의 마감 (마지막 요청부터 [editRoundWindow]). 그 전에 모든 요청이 정해지거나
  /// 방장이 정리하면 더 일찍 끝난다. 끝나면 통과한 요청과 반대가 더 많지 않은 요청을 합쳐 반영한다.
  final DateTime? editRoundUntil;

  /// 수정 요청에 반대를 받는 시간.
  /// 2026-11-26 모임 시나리오 시험: 10분 안에 과반 찬성을 모으게 했더니 참여자 요청의 59~93%가
  /// 반대 때문이 아니라 시간이 다 돼서 빠졌다 (6명 모임은 6%만 통과). 그래서 '반대가 더 많지 않으면 통과'로 바꾸고
  /// 반대할 시간을 30분 준다. 새 요청이 들어오면 그 요청도 30분을 온전히 받게 마감이 늘어난다.
  static const editRoundWindow = Duration(minutes: 30);

  /// 후보 묶음은 몇 번째까지 ('다 별로예요'로 새 후보를 받는 건 두 번까지).
  /// 2026-11-26 모임 시나리오 시험: 3명 중 2명이 까다로우면 '다 별로예요' → 새 후보가 최대 57번 반복됐다
  /// (새 후보마다 AI 약 12번 호출, 장소를 빼고 다시 찾을수록 후보도 나빠진다). 마지막 묶음에서는 '다 별로예요'를 받지 않는다.
  static const maxVoteRounds = 3;

  /// 이번이 마지막 후보 묶음인지 (새 후보를 더 받을 수 없다)
  bool get isLastVoteRound => round >= maxVoteRounds;

  /// '다 별로예요'로 새 후보를 몇 번 더 받을 수 있는지
  int get newCandidatesLeft => round >= maxVoteRounds ? 0 : maxVoteRounds - round;

  /// 마지막으로 반영된 수정 내용 (통과한 요청을 합친 결과, 한 줄씩)
  final List<String> lastEditChanges;

  /// 모두 투표했는데 과반이 없던 라운드 (이 라운드면 "과반이 없어요" 안내·알림)
  final int? voteStalledRound;

  /// 과반이 없다고 처음 확인한 시각. [voteStallGrace] 뒤에도 과반이 없으면 가장 많이 고른 코스로 정한다.
  final DateTime? voteStalledAt;

  /// 과반이 없을 때 표를 바꿀 시간
  static const voteStallGrace = Duration(minutes: 10);

  /// 2026-12-03 최종 방식(reports/모임 코스 짜기 최종 방식 2026-12-03.md): 처음부터 코스 1개를 짜고, 투표 대신
  /// 각자 [좋아요] 또는 [한 칸 바꾸기] 의견을 한 번 받아 마감에 한 번 합친다. 이 방식으로 진행하는 모임이면 true.
  /// 상태는 투표 중(voting)을 그대로 쓴다 (예전 앱이 모르는 상태를 '설문 중'으로 읽어 후보를 다시 만들지 않게).
  /// 의견 마감은 투표 마감([voteDeadline])과 같은 규칙이다.
  final bool opinionFlow;

  /// 의견을 합친 결과 (확정 뒤 각자에게 자기 결과를, 모두에게 바뀐 칸을 보여 준다)
  final List<GroupOpinionResult> opinionResults;

  /// 의견 합치기를 시작한 시각. 이때부터 의견을 받지 않는다. [mergingStaleAfter] 넘게 확정되지 않으면 다른 앱이 이어받는다.
  final DateTime? mergingAt;

  /// 확정 코스에서 예약이 필요한 곳을 누가 맡았는지 (장소 키 → 담당, 2026-12-07 docs/specs/reservation.md 4절)
  final Map<String, GroupReservation> reservations;

  /// 합치던 앱의 소식이 이만큼 없으면 다른 앱이 이어받는다 (후보 만들기와 같은 기준)
  static const mergingStaleAfter = Duration(minutes: 3);

  /// 의견을 받는 중인지 (합치기를 시작하기 전)
  bool get collectingOpinions => status == GroupStatus.voting && opinionFlow && mergingAt == null;

  /// 합치기가 멈춰 있는지 (합치던 앱이 꺼짐)
  bool get isMergingStale => mergingAt != null && Kst.now().difference(mergingAt!) > mergingStaleAfter;

  /// 의견을 기다리는 사람: 설문을 낸 사람 + 그 밖에 이번 코스에 의견을 낸 사람 ([votersAmong]과 같은 기준)
  List<GroupMember> opinionVotersAmong(List<GroupMember> members) {
    final voters = members.where((m) => m.isCompleted || m.respondedIn(round)).toList();
    return voters.isEmpty ? members : voters;
  }

  /// 2026-11-24 버그 점검 H6: 약속까지 이만큼은 남아야 보통 흐름(응답 → 의견 → 약속 10분 전 확정)이 들어간다.
  /// 2026-12-09: 이보다 가까우면 막지 않고 정한 때부터 마감을 잰다 (deadlineAnchorFor)
  static const minLeadTime = Duration(minutes: 40);

  /// 2026-12-09 번개 모임 기준: 약속까지 이만큼이 안 남으면 마감 시각 없이 방장이 마친다 (isFlashMeeting)
  static const flashLeadTime = Duration(minutes: 30);

  /// 약속이 가까워도 약속 시각을 정한 뒤 응답을 받는 최대 시간 (surveyCutoffFor)
  static const minSurveyWindow = Duration(minutes: 15);

  /// 2026-11-24 버그 점검 M20: 후보를 만드는 앱의 소식이 이만큼 없으면 다른 앱이 이어받는다 (전에는 시작부터 2분)
  static const generatingStaleAfter = Duration(minutes: 3);

  /// 만들기가 실패한 뒤 이만큼은 '다시 만드는 중'으로 보고 만드는 중 화면을 이어서 보여 준다 (2026-12-10)
  static const generateRetryWindow = Duration(minutes: 2);

  /// 다시 만들 때 처음 시작 시각을 이어 쓰는 한도. 이보다 오래됐으면 새로 시작한 것으로 본다 (2026-12-10)
  static const generateKeepStartFor = Duration(minutes: 5);

  /// 지금 라운드가 과반 없이 멈춰 있는지
  bool get voteStalled => status == GroupStatus.voting && voteStalledRound == round;

  /// 과반이 없을 때 자동으로 정하는 시각 (멈춰 있지 않으면 null)
  DateTime? get stallDecideAt =>
      voteStalled && voteStalledAt != null ? voteStalledAt!.add(voteStallGrace) : null;

  const GroupSession({
    required this.id,
    required this.hostId,
    required this.title,
    required this.status,
    required this.situation,
    this.situationNote = '',
    required this.date,
    required this.startTime,
    required this.durationHours,
    required this.meetingLocation,
    this.startPlace,
    this.courseSlots = const [],
    this.cafeKind,
    this.maxWalkMinutes = 20,
    this.transportMode = TransportMode.walk,
    this.reachRange = ReachRange.within20,
    required this.deadline,
    required this.inviteCode,
    this.honoreeId,
    this.expectedCount = 2,
    this.round = 0,
    this.voteDeadline,
    this.voteDeadlineEnabled = true,
    this.candidates = const [],
    this.excludedPlaceIds = const [],
    this.confirmedCandidateId,
    this.courseId,
    this.generatingAt,
    this.generatingBeat,
    this.generateFailedAt,
    this.scheduleSetAt,
    this.confirmReason,
    this.editProposals = const [],
    this.courseVersion = 0,
    this.voteStalledRound,
    this.voteStalledAt,
    this.editRoundUntil,
    this.lastEditChanges = const [],
    this.opinionFlow = false,
    this.opinionResults = const [],
    this.mergingAt,
    this.reservations = const {},
  });

  /// [stop]의 예약 담당 (아무도 안 맡았으면 null)
  GroupReservation? reservationOf(GroupStop stop) => reservations[stop.reservationKey];

  /// 이번에 찬반 중이거나 통과한 수정 요청 (지금 코스에 대한 것만, 올린 순서)
  List<CourseEditProposal> get activeProposals => editProposals
      .where((p) => p.isActive && p.baseVersion == courseVersion)
      .toList()
    ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  /// [userId]가 올린, 아직 정해지지 않았거나 통과한 수정 요청 (없으면 null)
  CourseEditProposal? activeProposalOf(String? userId) =>
      activeProposals.where((p) => p.byUserId == userId).firstOrNull;

  /// 후보 만들기가 멈춰 있는지: 만드는 앱의 마지막 소식이 [generatingStaleAfter] 넘게 없음
  /// 방금 후보 만들기가 실패해 응답 받는 중으로 돌아왔고, 곧 (이 앱이나 다른 앱이) 다시 만들 참인지 (2026-12-10).
  /// 이때는 대기실로 잠깐 돌아갔다가 만드는 중 화면이 0%부터 다시 나오지 않게, 만드는 중 화면을 그대로 둔다.
  bool get retryingGenerate {
    final failed = generateFailedAt;
    return status == GroupStatus.collecting &&
        failed != null &&
        generatingAt != null &&
        Kst.now().difference(failed) < generateRetryWindow;
  }

  /// 다시 만들 때 만드는 중 화면의 시작 시각을 처음 것으로 이어 쓸지 (이어받기, 실패 뒤 바로 다시 만들기)
  bool get keepsGeneratingStart {
    final start = generatingAt;
    if (start == null || Kst.now().difference(start) > generateKeepStartFor) return false;
    return status == GroupStatus.generating || retryingGenerate;
  }

  bool get isGeneratingStale {
    final last = generatingBeat ?? generatingAt;
    return last == null || Kst.now().difference(last) > generatingStaleAfter;
  }

  /// 2026-11-24 버그 점검 M16: 이번 투표의 투표 대상. 후보를 만들 때 설문을 낸 사람 + 그 밖에 이번 라운드에 투표한 사람.
  /// (설문을 놓친 사람도 투표할 수 있지만, 투표하지 않으면 '모두 투표'·과반을 기다리지 않는다)
  List<GroupMember> votersAmong(List<GroupMember> members) {
    final voters = members.where((m) => m.isCompleted || m.votesIn(round) != null).toList();
    return voters.isEmpty ? members : voters;
  }

  bool isHost(String? userId) => userId != null && userId == hostId;

  /// 코스 구성 한 줄 (예: "식사 → 동네 카페 → 술집"). 방장이 안 골랐으면 식사 → 카페 → 활동
  String get courseLabel => (courseSlots.isEmpty ? const ['식사', '카페', '활동'] : courseSlots)
      .map((s) => s == '카페' ? SurveyValues.cafeSlotLabel(cafeKind) : s)
      .join(' → ');

  /// 방장이 술집(2차) 칸을 골랐는지 (참여자 설문에 '술자리' 안내를 보여 준다)
  bool get hasBar => courseSlots.contains('술집');

  /// 약속 날짜가 오늘보다 이전인지 (지난 모임)
  bool get isPast {
    final now = Kst.now();
    return date.isBefore(DateTime(now.year, now.month, now.day));
  }

  bool get isDeadlinePassed =>
      deadline != null && Kst.now().isAfter(deadline!);

  bool get isVoteDeadlinePassed =>
      voteDeadline != null && Kst.now().isAfter(voteDeadline!);

  DateTime get meetingStart => DateTime(
        date.year,
        date.month,
        date.day,
        startTime.hour,
        startTime.minute,
      );

  /// 설문 강제 마감: 약속 1시간 30분 전. 약속이 가까우면 약속 시각을 정한 뒤 조금 더 (surveyCutoffFor, H6)
  DateTime get surveyCutoff => surveyCutoffFor(deadlineAnchor, since: scheduleSetAt);

  /// 마감을 잴 때 쓰는 약속 시각: 보통은 약속 시각, 약속까지 40분이 안 남았을 때 정했으면 정한 때 + 40분 (deadlineAnchorFor)
  DateTime get deadlineAnchor => deadlineAnchorFor(meetingStart, since: scheduleSetAt);

  /// 약속까지 30분이 안 남았을 때 정한 번개 모임인지 (마감 시각 없이 방장이 마친다, isFlashMeeting)
  bool get isFlash => isFlashMeeting(meetingStart, since: scheduleSetAt);

  /// 2026-11-24 버그 점검 H6: 강제 마감까지 응답이 없을 때 취소해도 되는지.
  /// 강제 마감이 약속 시각을 정한 때보다 앞이면(예전 모임·시계 차이) 응답할 시간이 없었던 것이라 취소하지 않는다.
  bool get canCancelForNoResponse {
    final since = scheduleSetAt;
    return since != null && surveyCutoff.isAfter(since);
  }

  /// 강제 마감 (R5): 설문은 약속 1시간 30분 전, 투표는 30분 전
  bool get isSurveyCutoffPassed => Kst.now().isAfter(surveyCutoff);

  bool get isVoteCutoffPassed =>
      Kst.now().isAfter(voteCutoffFor(deadlineAnchor));

  GroupCandidate? get confirmedCandidate {
    for (final candidate in candidates) {
      if (candidate.id == confirmedCandidateId) return candidate;
    }
    return null;
  }

  /// 코스 추천 서비스에 넘기기 위한 약속 정보
  CourseFlowData toFlowData() => CourseFlowData(mode: FlowMode.friends)
    ..date = date
    ..startTime = startTime
    ..durationHours = durationHours
    ..meetingLocation = meetingLocation
    ..startPlace = startPlace
    ..situation = situation
    ..situationNote = situationNote
    ..cafeKind = cafeKind
    // 확정 뒤 다시 추천·채팅 수정도 방장이 정한 걷는 시간·이동 방법을 지킨다.
    ..maxWalkMinutes = maxWalkMinutes
    ..transportMode = transportMode
    ..reachRange = reachRange
    ..courseSlots.addAll(courseSlots);

  factory GroupSession.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final map = doc.data() ?? <String, dynamic>{};

    DateTime toDate(dynamic value) =>
        value is Timestamp ? Kst.fromTimestamp(value) : Kst.now();

    final timeParts = (map['startTime'] ?? '18:00').toString().split(':');
    final location = map['meetingLocation'];
    final voteDeadline = map['voteDeadline'];
    // 2026-12-03 설문 바꾸기: 예전 상황(생일·데이트 등)은 새 상황으로
    final situation = SurveyValues.situation(map['situation']?.toString(), (map['situationNote'] ?? '').toString());

    return GroupSession(
      id: doc.id,
      hostId: (map['hostId'] ?? '').toString(),
      title: (map['title'] ?? '모임').toString(),
      status: GroupStatus.values.firstWhere(
        (s) => s.name == map['status'],
        orElse: () => GroupStatus.collecting,
      ),
      situation: situation.situation,
      situationNote: situation.note,
      date: toDate(map['date']),
      startTime: TimeOfDay(
        hour: int.tryParse(timeParts.first) ?? 18,
        minute: int.tryParse(timeParts.length > 1 ? timeParts[1] : '0') ?? 0,
      ),
      durationHours: (map['durationHours'] as num?)?.toInt() ?? 4,
      meetingLocation: location is Map<String, dynamic>
          ? SelectedLocation.fromMap(location)
          : null,
      startPlace: RestoreCodec.startPlaceFromMap(map['startPlace']),
      courseSlots: (map['courseSlots'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      // 예전 '커피'·'디저트'는 상관없음으로 (동네 카페·프랜차이즈만 남았다)
      cafeKind: SurveyValues.cafeKind(map['cafeKind']?.toString()),
      maxWalkMinutes: (map['maxWalkMinutes'] as num?)?.toInt() ?? 20,
      transportMode: TransportMode.fromName(map['transportMode']?.toString()),
      reachRange: ReachRange.fromMinutes((map['reachMinutes'] as num?)?.toInt()),
      deadline: map['deadline'] is Timestamp
          ? Kst.fromTimestamp(map['deadline'] as Timestamp)
          : null,
      inviteCode: (map['inviteCode'] ?? '').toString(),
      honoreeId: map['honoreeId']?.toString(),
      // 예상 인원이 없던 예전 모임은 최소 2명으로 본다.
      expectedCount: (map['expectedCount'] as num?)?.toInt() ?? 2,
      round: (map['round'] as num?)?.toInt() ?? 0,
      voteDeadline: voteDeadline is Timestamp ? Kst.fromTimestamp(voteDeadline) : null,
      voteDeadlineEnabled: map['voteDeadlineEnabled'] != false,
      candidates: (map['candidates'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(GroupCandidate.fromMap)
          .toList(),
      excludedPlaceIds: (map['excludedPlaceIds'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      confirmedCandidateId: map['confirmedCandidateId']?.toString(),
      courseId: map['courseId']?.toString(),
      confirmReason: map['confirmReason']?.toString(),
      generatingAt: map['generatingAt'] is Timestamp
          ? Kst.fromTimestamp(map['generatingAt'] as Timestamp)
          : null,
      generatingBeat: map['generatingBeat'] is Timestamp
          ? Kst.fromTimestamp(map['generatingBeat'] as Timestamp)
          : null,
      generateFailedAt: map['generateFailedAt'] is Timestamp
          ? Kst.fromTimestamp(map['generateFailedAt'] as Timestamp)
          : null,
      // 약속 시각을 정한 때가 없던 예전 모임은 만든 때 (서버 시각이 아직 안 채워졌으면 null)
      scheduleSetAt: map['scheduleSetAt'] is Timestamp
          ? Kst.fromTimestamp(map['scheduleSetAt'] as Timestamp)
          : map['createdAt'] is Timestamp
              ? Kst.fromTimestamp(map['createdAt'] as Timestamp)
              : null,
      editProposals: (map['editProposals'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(CourseEditProposal.fromMap)
          .toList(),
      courseVersion: (map['courseVersion'] as num?)?.toInt() ?? 0,
      voteStalledRound: (map['voteStalledRound'] as num?)?.toInt(),
      voteStalledAt: map['voteStalledAt'] is Timestamp
          ? Kst.fromTimestamp(map['voteStalledAt'] as Timestamp)
          : null,
      editRoundUntil: map['editRoundUntil'] is Timestamp
          ? Kst.fromTimestamp(map['editRoundUntil'] as Timestamp)
          : null,
      lastEditChanges: (map['lastEditChanges'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      opinionFlow: map['opinionFlow'] == true,
      opinionResults: [
        for (final r in (map['opinionResults'] as List<dynamic>? ?? const []))
          if (r is Map) GroupOpinionResult.fromMap(Map<String, dynamic>.from(r)),
      ],
      mergingAt: map['mergingAt'] is Timestamp ? Kst.fromTimestamp(map['mergingAt'] as Timestamp) : null,
      reservations: GroupReservation.mapOf(map['reservations']),
    );
  }
}

/// 모임 설문 응답 (Firestore group_preferences/{sessionId}_{userId})
class GroupSurveyAnswer {
  final String userId;
  final UserPreferences preferences;

  /// 한 줄 메모 (예: "오늘은 많이 걷기 싫어요")
  final String note;

  /// 이번 코스의 칸을 중요한 순서대로 (예: ['카페', '활동', '식사'], 2026-12-09 설문 '중요한 순서대로 눌러 주세요').
  /// 이번 모임에만 쓰는 답이라 '내 취향'(UserPreferences)이 아니라 응답 문서의 slotRanks에 둔다.
  /// 비어 있으면 칸마다 같은 무게로 본다 (예전 응답·안 고른 사람, 지금까지와 같다). [GroupRecommendService.slotFactor]
  final List<String> slotRanks;

  const GroupSurveyAnswer({
    required this.preferences,
    required this.note,
    this.userId = '',
    this.slotRanks = const [],
  });

  /// 순위를 매길 수 있는 칸 (코스 구성의 칸 이름)
  static const List<String> rankableSlots = ['식사', '카페', '활동', '술집'];

  /// 칸 순위는 3순위까지
  static const int maxSlotRanks = 3;

  /// 저장된 칸 순위를 읽는다: 아는 칸만, 겹치면 앞의 것만, 3순위까지
  static List<String> slotRanksFrom(Object? raw) {
    final out = <String>[];
    for (final v in (raw is List ? raw : const [])) {
      final slot = v.toString();
      if (rankableSlots.contains(slot) && !out.contains(slot)) out.add(slot);
      if (out.length == maxSlotRanks) break;
    }
    return out;
  }
}

/// 모임 참여자 (Firestore group_members/{sessionId}_{userId})
class GroupMember {
  final String sessionId;
  final String userId;
  final String nickname;
  final bool isHost;

  /// 취향 설문 완료 여부
  final bool isCompleted;
  final DateTime joinedAt;

  /// '괜찮아요' 투표: 괜찮은 후보 id 목록(A/B/C 여러 개) 또는 [[voteNone]].
  /// voteRound가 현재 라운드와 같을 때만 유효하다.
  final List<String> votes;
  final int voteRound;

  /// 의견 받기([GroupSession.opinionFlow])에서 낸 의견 ([좋아요] 또는 [한 칸 바꾸기]). 마감 전까지 바꿀 수 있다.
  final GroupOpinion? opinion;

  /// 'AI에게 수정 요청하기'로 낸 요청 (2026-12-07, 최대 3개·한 칸에 하나). [requestsIn]으로 이번 코스 것만 쓴다.
  final List<GroupRequest> requests;

  const GroupMember({
    required this.sessionId,
    required this.userId,
    required this.nickname,
    required this.isHost,
    required this.isCompleted,
    required this.joinedAt,
    this.votes = const [],
    this.voteRound = -1,
    this.opinion,
    this.requests = const [],
  });

  static String docId(String sessionId, String userId) => '${sessionId}_$userId';

  /// 현재 라운드에 제출한 투표 (안 했거나 이전 라운드 표면 null)
  List<String>? votesIn(int round) =>
      voteRound == round && votes.isNotEmpty ? votes : null;

  /// 이 코스([round])에 낸 의견 (안 냈거나 예전 코스에 낸 의견이면 null)
  GroupOpinion? opinionIn(int round) => opinion != null && opinion!.round == round ? opinion : null;

  /// 이 코스([round])에 낸 요청 (순위 순, 같은 칸은 하나, 최대 3개). 예전 '한 칸 바꾸기' 의견은 요청 하나로 읽는다.
  List<GroupRequest> requestsIn(int round) {
    final legacy = opinionIn(round);
    return GroupRequest.normalized([
      for (final r in requests)
        if (r.round == round) r,
      if (legacy != null && legacy.isChange)
        if (GroupRequest.fromOpinion(legacy) case final r?) r,
    ]);
  }

  /// 이 코스에 [이대로 좋아요]를 눌렀는지 (요청이 있으면 아니다)
  bool likedIn(int round) => (opinionIn(round)?.isLike ?? false) && requestsIn(round).isEmpty;

  /// 이 코스에 응답했는지: [이대로 좋아요] 또는 요청 1개 이상
  bool respondedIn(int round) => likedIn(round) || requestsIn(round).isNotEmpty;

  factory GroupMember.fromMap(Map<String, dynamic> map) {
    final joinedAt = map['joinedAt'];

    return GroupMember(
      sessionId: (map['sessionId'] ?? '').toString(),
      userId: (map['userId'] ?? '').toString(),
      nickname: (map['nickname'] ?? '참여자').toString(),
      isHost: map['isHost'] == true,
      isCompleted: map['isCompleted'] == true,
      // 서버 시간이 아직 안 채워진 직후에는 null일 수 있다.
      joinedAt: joinedAt is Timestamp ? Kst.fromTimestamp(joinedAt) : Kst.now(),
      votes: (map['votes'] as List<dynamic>? ?? [])
          .map((v) => v.toString())
          .toList(),
      voteRound: (map['voteRound'] as num?)?.toInt() ?? -1,
      opinion: GroupOpinion.fromMap((map['userId'] ?? '').toString(), map['opinion']),
      requests: [
        for (final r in (map['requests'] as List<dynamic>? ?? const []))
          if (GroupRequest.fromMap(r) case final request?) request,
      ],
    );
  }
}

/// 일정 탭에서 모임 일정의 코스를 누가 고치는지 (2026-12-08 B안, docs/specs/group_recommend.md '확정 뒤').
/// 확정 뒤에는 방장만 모두의 코스를 고친다. 친구 일정 화면에는 연필 대신 '코스는 방장 ○○님이 고쳐요' 한 줄.
/// (전에는 누구나 '내 일정만' 고칠 수 있어서, 고친 사람만 친구들과 다른 가게를 가리키고 그 뒤 방장이 고친 것도 받지 못했다.
///  그 편집은 모임 코스 문서만 읽어서 다시 추천이 못 먹는 것·취향도 몰랐다)
enum ScheduleEditRole {
  /// 내 일정만 고친다: 혼자 코스, 지워진 모임, 예전에 '내 일정만' 고쳐 둔 일정
  personal,

  /// 방장: 모두의 코스를 고친다. 저장하면 친구 일정도 같이 바뀐다
  host,

  /// 친구: 고치지 않는다 (바꾸고 싶은 곳은 방장에게 말한다)
  friend;

  /// [session]: 일정 코스의 모임 (지워졌으면 null). [scheduleCourseId]: 내 일정이 가리키는 코스. [userId]: 나
  static ScheduleEditRole of({
    required GroupSession? session,
    required String scheduleCourseId,
    required String? userId,
  }) {
    if (session == null) return personal;
    // 예전에 '내 일정만' 고친 일정은 모임 코스가 아니라 그때 만든 내 코스를 가리킨다 (모임 id는 옮겨 적혀 있다).
    // 모임에 코스 id가 없던 예전 모임은 모임 코스로 본다.
    final shared = session.courseId;
    if (shared != null && shared.isNotEmpty && shared != scheduleCourseId) return personal;
    return session.isHost(userId) ? host : friend;
  }
}
