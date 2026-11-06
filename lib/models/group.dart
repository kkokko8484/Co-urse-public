import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'models.dart';

/// 모임 진행 상태 (docs/specs/group_recommend.md)
/// generating은 후보를 만드는 동안 다른 참여자의 앱이 중복 생성하지 않도록 거는 잠금 상태다.
/// cancelled는 강제 마감까지 아무도 응답하지 않아 취소된 모임이다.
enum GroupStatus { collecting, generating, voting, confirmed, cancelled }

/// 방장 설정과 상관없이 설문을 강제로 마감하는 시각: 약속 1시간 30분 전
DateTime surveyCutoffFor(DateTime meetingStart) =>
    meetingStart.subtract(const Duration(minutes: 90));

/// 방장 설정과 상관없이 투표를 강제로 마감하는 시각: 약속 30분 전
DateTime voteCutoffFor(DateTime meetingStart) =>
    meetingStart.subtract(const Duration(minutes: 30));

/// 투표에서 '다 별로예요'를 나타내는 값 (votes가 [voteNone] 하나뿐)
const String voteNone = 'none';

/// 후보 코스 안의 장소 하나
class GroupStop {
  final String category; // 식사 / 카페 / 활동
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
  });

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
      };

  factory GroupStop.fromMap(Map<String, dynamic> map) => GroupStop(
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
      );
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
      );
}

/// 친구들과 함께 만드는 모임 (Firestore group_sessions/{id})
class GroupSession {
  final String id;
  final String hostId;
  final String title;
  final GroupStatus status;
  final String? situation;
  final DateTime date;
  final TimeOfDay startTime;
  final int durationHours;
  final SelectedLocation? meetingLocation;

  /// 방장이 고른 코스 구성 (식사·카페·활동, 누른 순서). 비어 있으면 식사 → 카페 → 활동
  final List<String> courseSlots;

  /// 방장이 정한 장소 사이 최대 도보 시간(분): 10 / 15 / 20. 기본 20
  final int maxWalkMinutes;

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

  /// 후보 만들기를 시작한 시각 (멈춘 생성을 다른 앱이 이어받을지 판단)
  final DateTime? generatingAt;

  const GroupSession({
    required this.id,
    required this.hostId,
    required this.title,
    required this.status,
    required this.situation,
    required this.date,
    required this.startTime,
    required this.durationHours,
    required this.meetingLocation,
    this.courseSlots = const [],
    this.maxWalkMinutes = 20,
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
    this.confirmReason,
  });

  /// 후보 만들기가 2분 넘게 멈춰 있는지
  bool get isGeneratingStale =>
      generatingAt == null ||
      DateTime.now().difference(generatingAt!) > const Duration(minutes: 2);

  bool isHost(String? userId) => userId != null && userId == hostId;

  /// 약속 날짜가 오늘보다 이전인지 (지난 모임)
  bool get isPast {
    final now = DateTime.now();
    return date.isBefore(DateTime(now.year, now.month, now.day));
  }

  bool get isDeadlinePassed =>
      deadline != null && DateTime.now().isAfter(deadline!);

  bool get isVoteDeadlinePassed =>
      voteDeadline != null && DateTime.now().isAfter(voteDeadline!);

  DateTime get meetingStart => DateTime(
        date.year,
        date.month,
        date.day,
        startTime.hour,
        startTime.minute,
      );

  /// 강제 마감 (R5): 설문은 약속 1시간 30분 전, 투표는 30분 전
  bool get isSurveyCutoffPassed =>
      DateTime.now().isAfter(surveyCutoffFor(meetingStart));

  bool get isVoteCutoffPassed =>
      DateTime.now().isAfter(voteCutoffFor(meetingStart));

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
    ..situation = situation
    ..courseSlots.addAll(courseSlots);

  factory GroupSession.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final map = doc.data() ?? <String, dynamic>{};

    DateTime toDate(dynamic value) =>
        value is Timestamp ? value.toDate() : DateTime.now();

    final timeParts = (map['startTime'] ?? '18:00').toString().split(':');
    final location = map['meetingLocation'];
    final voteDeadline = map['voteDeadline'];

    return GroupSession(
      id: doc.id,
      hostId: (map['hostId'] ?? '').toString(),
      title: (map['title'] ?? '모임').toString(),
      status: GroupStatus.values.firstWhere(
        (s) => s.name == map['status'],
        orElse: () => GroupStatus.collecting,
      ),
      situation: map['situation']?.toString(),
      date: toDate(map['date']),
      startTime: TimeOfDay(
        hour: int.tryParse(timeParts.first) ?? 18,
        minute: int.tryParse(timeParts.length > 1 ? timeParts[1] : '0') ?? 0,
      ),
      durationHours: (map['durationHours'] as num?)?.toInt() ?? 4,
      meetingLocation: location is Map<String, dynamic>
          ? SelectedLocation.fromMap(location)
          : null,
      courseSlots: (map['courseSlots'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      maxWalkMinutes: (map['maxWalkMinutes'] as num?)?.toInt() ?? 20,
      deadline: map['deadline'] is Timestamp
          ? (map['deadline'] as Timestamp).toDate()
          : null,
      inviteCode: (map['inviteCode'] ?? '').toString(),
      honoreeId: map['honoreeId']?.toString(),
      // 예상 인원이 없던 예전 모임은 최소 2명으로 본다.
      expectedCount: (map['expectedCount'] as num?)?.toInt() ?? 2,
      round: (map['round'] as num?)?.toInt() ?? 0,
      voteDeadline: voteDeadline is Timestamp ? voteDeadline.toDate() : null,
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
          ? (map['generatingAt'] as Timestamp).toDate()
          : null,
    );
  }
}

/// 모임 설문 응답 (Firestore group_preferences/{sessionId}_{userId})
class GroupSurveyAnswer {
  final String userId;
  final UserPreferences preferences;

  /// 한 줄 메모 (예: "오늘은 많이 걷기 싫어요")
  final String note;

  const GroupSurveyAnswer({
    required this.preferences,
    required this.note,
    this.userId = '',
  });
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

  const GroupMember({
    required this.sessionId,
    required this.userId,
    required this.nickname,
    required this.isHost,
    required this.isCompleted,
    required this.joinedAt,
    this.votes = const [],
    this.voteRound = -1,
  });

  static String docId(String sessionId, String userId) => '${sessionId}_$userId';

  /// 현재 라운드에 제출한 투표 (안 했거나 이전 라운드 표면 null)
  List<String>? votesIn(int round) =>
      voteRound == round && votes.isNotEmpty ? votes : null;

  factory GroupMember.fromMap(Map<String, dynamic> map) {
    final joinedAt = map['joinedAt'];

    return GroupMember(
      sessionId: (map['sessionId'] ?? '').toString(),
      userId: (map['userId'] ?? '').toString(),
      nickname: (map['nickname'] ?? '참여자').toString(),
      isHost: map['isHost'] == true,
      isCompleted: map['isCompleted'] == true,
      // 서버 시간이 아직 안 채워진 직후에는 null일 수 있다.
      joinedAt: joinedAt is Timestamp ? joinedAt.toDate() : DateTime.now(),
      votes: (map['votes'] as List<dynamic>? ?? [])
          .map((v) => v.toString())
          .toList(),
      voteRound: (map['voteRound'] as num?)?.toInt() ?? -1,
    );
  }
}
