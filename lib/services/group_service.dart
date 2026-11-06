import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/group.dart';
import '../models/models.dart';
import 'auth_stream.dart';
import 'group_recommend_service.dart';

/// 모임 관련 오류를 사용자에게 보여줄 문장으로 바꾼다.
String groupErrorMessage(Object e) {
  if (e is FirebaseAuthException &&
      (e.code == 'operation-not-allowed' ||
          e.code == 'admin-restricted-operation')) {
    debugPrint('익명 로그인 실패: ${e.code} ${e.message}');
    return 'Firebase 콘솔에서 익명 로그인을 켜야 가입 없이 참여할 수 있어요. (${e.code})';
  }
  if (e is FirebaseException && e.code == 'permission-denied') {
    return '접근 권한이 없어요. Firestore 보안 규칙을 확인해 주세요.';
  }
  final text = e.toString();
  return text.startsWith('Exception: ') ? text.substring(11) : text;
}

/// 모임 날짜 표시: 10월 31일 (금) 18:00 ~ 22:00
String formatGroupSchedule(DateTime date, TimeOfDay start, int durationHours) {
  const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
  final endMinutes = start.hour * 60 + start.minute + durationHours * 60;

  String hm(int minutes) {
    final m = minutes % (24 * 60);
    return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  }

  return '${date.month}월 ${date.day}일 (${weekdays[date.weekday - 1]}) '
      '${hm(start.hour * 60 + start.minute)} ~ ${hm(endMinutes)}';
}

/// 마감 표시: 10/28(화) 21:00까지
String formatDeadline(DateTime deadline) {
  const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
  return '${deadline.month}/${deadline.day}(${weekdays[deadline.weekday - 1]}) '
      '${deadline.hour.toString().padLeft(2, '0')}:${deadline.minute.toString().padLeft(2, '0')}까지';
}

/// 친구들과 함께 만드는 모임: 방 만들기, 초대 코드 참여, 대기실 실시간 조회.
class GroupService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  CollectionReference<Map<String, dynamic>> get _sessions =>
      _firestore.collection('group_sessions');
  CollectionReference<Map<String, dynamic>> get _members =>
      _firestore.collection('group_members');

  String? get currentUserId => _auth.currentUser?.uid;

  /// 로그인하지 않았으면 익명 로그인한다. (친구는 가입 없이 참여)
  /// 나중에 회원가입하면 같은 uid로 연결되어 모임 기록이 이어진다.
  Future<User> ensureSignedIn() async {
    final user = _auth.currentUser;
    if (user != null) return user;

    final credential = await _auth.signInAnonymously();
    return credential.user!;
  }

  /// 회원이면 저장된 닉네임 (참여 화면에서 미리 채우기용)
  Future<String?> savedNickname() async {
    final user = _auth.currentUser;
    if (user == null || user.isAnonymous) return null;

    final doc = await _firestore.collection('users').doc(user.uid).get();
    return doc.data()?['nickname']?.toString() ?? user.displayName;
  }

  /// 설문 마감 기본값(방장이 바꿀 수 있음): 3시간 (약속까지 4시간 미만이면 30분).
  /// 투표 시간과 약속 1시간 전 확정을 남길 수 있게 앞당긴다.
  static DateTime surveyDeadline(DateTime meetingStart) {
    final now = DateTime.now();
    final urgent = meetingStart.difference(now) < const Duration(hours: 4);
    final wanted = now.add(urgent ? const Duration(minutes: 30) : const Duration(hours: 3));
    final latest = meetingStart.subtract(
      urgent ? const Duration(minutes: 90) : const Duration(hours: 2),
    );
    final result = _clamp(wanted, latest, now);
    // 강제 마감(약속 1시간 30분 전)보다 늦을 수 없다.
    final cutoff = surveyCutoffFor(meetingStart);
    return result.isAfter(cutoff) ? cutoff : result;
  }

  /// 투표 마감: 1시간 (약속까지 4시간 미만이면 30분). 약속 1시간 전에는 확정되게 한다.
  static DateTime voteDeadline(DateTime meetingStart) {
    final now = DateTime.now();
    final urgent = meetingStart.difference(now) < const Duration(hours: 4);
    final wanted = now.add(urgent ? const Duration(minutes: 30) : const Duration(hours: 1));
    final result =
        _clamp(wanted, meetingStart.subtract(const Duration(hours: 1)), now);
    // 강제 마감(약속 30분 전)보다 늦을 수 없다.
    final cutoff = voteCutoffFor(meetingStart);
    return result.isAfter(cutoff) ? cutoff : result;
  }

  /// 원하는 시각이 늦으면 latest로 당기되, 최소 10분은 남긴다.
  static DateTime _clamp(DateTime wanted, DateTime latest, DateTime now) {
    final minimum = now.add(const Duration(minutes: 10));
    final result = wanted.isAfter(latest) ? latest : wanted;
    return result.isBefore(minimum) ? minimum : result;
  }

  /// 방 만들기. 만든 사람은 방장으로 참여자에 추가된다.
  /// [deadline]은 방장이 정한 설문 마감 (null이면 마감 없음)
  Future<String> createSession({
    required CourseFlowData data,
    required String title,
    required String hostNickname,
    required int expectedCount,
    int maxWalkMinutes = 20,
    required DateTime? deadline,
    required DateTime? voteDeadline,
  }) async {
    final user = await ensureSignedIn();
    final code = await _uniqueInviteCode();
    final date = data.date ?? DateTime.now();

    final ref = await _sessions.add({
      'hostId': user.uid,
      'title': title.trim(),
      'status': GroupStatus.collecting.name,
      'situation': data.situation,
      'date': Timestamp.fromDate(DateTime(date.year, date.month, date.day)),
      'startTime': _formatTime(data.startTime),
      'durationHours': data.durationHours,
      'meetingLocation': data.meetingLocation?.toMap(),
      // 방장이 고른 코스 구성 (비어 있으면 식사 → 카페 → 활동)
      'courseSlots': data.courseSlots,
      // 방장이 정한 장소 사이 최대 도보 시간(분)
      'maxWalkMinutes': maxWalkMinutes,
      'deadline': deadline == null ? null : Timestamp.fromDate(deadline),
      // 방장이 정한 투표 마감 (후보가 나올 때 적용, 꺼 두면 null)
      'voteDeadline': voteDeadline == null ? null : Timestamp.fromDate(voteDeadline),
      'voteDeadlineEnabled': voteDeadline != null,
      'inviteCode': code,
      'expectedCount': expectedCount,
      'honoreeId': null,
      'courseId': null,
      'createdAt': FieldValue.serverTimestamp(),
    });

    await _addMember(
      sessionId: ref.id,
      userId: user.uid,
      nickname: hostNickname,
      isHost: true,
    );

    return ref.id;
  }

  /// 초대 코드로 참여. 이미 참여했으면 닉네임만 갱신하고 같은 방을 돌려준다.
  Future<String> joinByCode({
    required String code,
    required String nickname,
  }) async {
    final normalized = code.trim().toUpperCase();

    // 보안 규칙상 로그인(익명 포함)해야 모임을 찾을 수 있어서, 코드를 찾기 전에 로그인한다.
    final user = await ensureSignedIn();
    final snapshot =
        await _sessions.where('inviteCode', isEqualTo: normalized).get();

    final candidates = snapshot.docs
        .map(GroupSession.fromDoc)
        // 확정·취소됐거나 약속 날짜가 지난 모임에는 들어갈 수 없다.
        .where((session) => !_isClosed(session))
        .toList();

    if (candidates.isEmpty) {
      throw Exception('초대 코드를 찾을 수 없어요. 코드를 다시 확인해 주세요.');
    }

    final session = candidates.first;

    await _addMember(
      sessionId: session.id,
      userId: user.uid,
      nickname: nickname,
      isHost: session.isHost(user.uid),
    );

    return session.id;
  }

  Stream<GroupSession?> watchSession(String sessionId) {
    return _sessions.doc(sessionId).snapshots().map(
          (doc) => doc.exists ? GroupSession.fromDoc(doc) : null,
        );
  }

  /// 참여 순서대로 (방장이 맨 앞)
  Stream<List<GroupMember>> watchMembers(String sessionId) {
    return _members
        .where('sessionId', isEqualTo: sessionId)
        .snapshots()
        .map((snapshot) {
      final members =
          snapshot.docs.map((doc) => GroupMember.fromMap(doc.data())).toList();
      members.sort((a, b) {
        if (a.isHost != b.isHost) return a.isHost ? -1 : 1;
        return a.joinedAt.compareTo(b.joinedAt);
      });
      return members;
    });
  }

  /// 내가 참여 중인 모임 (확정되지 않은 것만, 최신순)
  Stream<List<GroupSession>> watchMySessions() {
    return switchOnAuthChanges((user) {
      if (user == null) return Stream.value(const <GroupSession>[]);

      return _members
          .where('userId', isEqualTo: user.uid)
          .snapshots()
          .asyncMap((snapshot) async {
        final sessions = await Future.wait(
          snapshot.docs.map((doc) async {
            final sessionId = doc.data()['sessionId']?.toString() ?? '';
            if (sessionId.isEmpty) return null;
            final sessionDoc = await _sessions.doc(sessionId).get();
            return sessionDoc.exists ? GroupSession.fromDoc(sessionDoc) : null;
          }),
        );

        return sessions
            .whereType<GroupSession>()
            // 확정·취소됐거나 약속 날짜가 지난 모임은 목록에서 뺀다.
            .where((session) => !_isClosed(session))
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
      });
    });
  }

  /// 알림용: 내가 참여한 모임과 내 참여 정보(설문·투표 여부). 확정·취소된 모임도 포함하고,
  /// 약속 날짜가 지난 모임만 뺀다.
  Stream<List<(GroupSession, GroupMember)>> watchMyGroupStates() {
    return switchOnAuthChanges((user) {
      if (user == null) return Stream.value(const <(GroupSession, GroupMember)>[]);

      // 내 참여 정보가 바뀌면 모임 목록을 다시 잡고, 모임마다 상태(투표 시작·확정)를 실시간으로 따라간다.
      late StreamController<List<(GroupSession, GroupMember)>> controller;
      StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? membersSub;
      final sessionSubs = <StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>>[];
      var members = <GroupMember>[];
      final sessions = <String, GroupSession>{};

      void emit() {
        controller.add([
          for (final me in members)
            if (sessions[me.sessionId] case final session? when !session.isPast) (session, me),
        ]);
      }

      Future<void> cancelSessions() async {
        for (final sub in sessionSubs) {
          await sub.cancel();
        }
        sessionSubs.clear();
      }

      controller = StreamController<List<(GroupSession, GroupMember)>>(
        onListen: () {
          membersSub = _members.where('userId', isEqualTo: user.uid).snapshots().listen(
            (snapshot) async {
              members = snapshot.docs
                  .map((doc) => GroupMember.fromMap(doc.data()))
                  .where((m) => m.sessionId.isNotEmpty)
                  .toList();
              await cancelSessions();
              sessions.clear();
              if (members.isEmpty) emit();
              for (final me in members) {
                sessionSubs.add(_sessions.doc(me.sessionId).snapshots().listen(
                  (doc) {
                    if (doc.exists) sessions[me.sessionId] = GroupSession.fromDoc(doc);
                    emit();
                  },
                  onError: controller.addError,
                ));
              }
            },
            onError: controller.addError,
          );
        },
        onCancel: () async {
          await membersSub?.cancel();
          await cancelSessions();
        },
      );
      return controller.stream;
    });
  }

  /// 방장: 날짜·시간·장소·예상 인원 수정 (단톡방에서 약속이 바뀐 경우)
  Future<void> updateSchedule({
    required String sessionId,
    required DateTime date,
    required TimeOfDay startTime,
    required int durationHours,
    required SelectedLocation? meetingLocation,
    required int expectedCount,
    required DateTime? deadline,
    required DateTime? voteDeadline,
  }) {
    return _sessions.doc(sessionId).update({
      'deadline': deadline == null ? null : Timestamp.fromDate(deadline),
      'voteDeadline': voteDeadline == null ? null : Timestamp.fromDate(voteDeadline),
      'voteDeadlineEnabled': voteDeadline != null,
      'date': Timestamp.fromDate(DateTime(date.year, date.month, date.day)),
      'startTime': _formatTime(startTime),
      'durationHours': durationHours,
      'meetingLocation': meetingLocation?.toMap(),
      'expectedCount': expectedCount,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// 이 모임에 내가 제출한 취향 (없으면 null). 응답 수정 시 미리 채우기용.
  Future<GroupSurveyAnswer?> loadMyAnswer(String sessionId) async {
    final uid = currentUserId;
    if (uid == null) return null;

    final doc = await _firestore
        .collection('group_preferences')
        .doc(GroupMember.docId(sessionId, uid))
        .get();
    final data = doc.data();
    if (data == null) return null;

    return GroupSurveyAnswer(
      preferences: UserPreferences.fromMap(data),
      note: data['note']?.toString() ?? '',
    );
  }

  /// 설문 제출: 멤버별 취향을 저장하고 참여자 상태를 '응답 완료'로 바꾼다.
  /// 모임 취향은 '내 취향'(UserPreferences)과 같은 형식으로 저장한다.
  Future<void> submitAnswer({
    required String sessionId,
    required UserPreferences preferences,
    required String note,
  }) async {
    final user = await ensureSignedIn();
    final id = GroupMember.docId(sessionId, user.uid);

    final session = await _sessions.doc(sessionId).get();
    if (GroupSession.fromDoc(session).status != GroupStatus.collecting) {
      throw Exception('이미 코스 만들기가 시작되어 응답을 바꿀 수 없어요.');
    }

    final batch = _firestore.batch();
    batch.set(_firestore.collection('group_preferences').doc(id), {
      'sessionId': sessionId,
      'userId': user.uid,
      ...preferences.toMap(),
      'note': note.trim(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    batch.update(_members.doc(id), {'isCompleted': true});
    await batch.commit();
  }

  // ── 자동 진행 (방장이 누를 버튼 없이) ──
  //
  // 서버(Cloud Functions)가 생기기 전까지는 대기실을 열어 둔 참여자의 앱이 조건을 확인해 진행한다.
  // 여러 명의 앱이 동시에 진행하지 않도록 상태 변경은 트랜잭션으로 잠근다.

  /// 대기실이 갱신될 때마다(그리고 주기적으로) 호출: 조건이 되면 다음 단계로 넘긴다.
  Future<void> advanceIfReady(
    GroupSession session,
    List<GroupMember> members,
  ) async {
    if (members.isEmpty) return;

    switch (session.status) {
      case GroupStatus.collecting:
        // 예상 인원만큼 응답했고, 들어와 있는 사람이 모두 응답했으면 바로 진행.
        // (방장 혼자 먼저 응답했다고 진행되지 않도록 예상 인원을 기다린다)
        final responded = members.where((m) => m.isCompleted).length;
        final everyoneExpectedResponded = responded >= session.expectedCount &&
            responded == members.length;

        // 방장이 정한 마감이 지나면 응답한 사람(2명 이상) 기준으로 진행.
        // 1명뿐이면 계속 기다리다가 2명째가 응답하는 순간 진행한다. (마감은 방장이 바꿀 수 있음)
        final deadlineReady = session.isDeadlinePassed && responded >= 2;

        // 강제 마감(약속 1시간 30분 전): 한 명이라도 응답했으면 그 응답으로 진행하고,
        // 아무도 응답하지 않았으면 모임을 취소한다.
        if (session.isSurveyCutoffPassed && responded == 0) {
          await _cancel(session.id);
        } else if (everyoneExpectedResponded ||
            deadlineReady ||
            session.isSurveyCutoffPassed) {
          await _generateCandidates(session.id, from: GroupStatus.collecting);
        }
      case GroupStatus.generating:
        // 후보를 만들던 앱이 중간에 꺼진 경우(2분 이상 멈춤) 다른 앱이 이어서 만든다.
        if (session.isGeneratingStale) {
          await _generateCandidates(session.id, from: GroupStatus.generating);
        }
      case GroupStatus.voting:
        // 마감 전 조기 확정: 모두 투표했고, 한 코스를 과반수가 괜찮다고 했거나
        // '다 별로예요'가 과반수면 바로 처리한다.
        // 과반수가 없으면 마감까지 기다린다 (그사이 투표를 바꿀 수 있다).
        // 투표 마감을 꺼 두었다면 모두 투표했을 때 동점 순서로 바로 정한다.
        final tally = _tally(session, members);
        final allVoted = tally.voted == members.length;
        final half = members.length / 2;
        final decided =
            tally.bestApprovals > half || tally.noneCount > half;

        // 강제 마감(약속 30분 전)이 지나면 지금까지의 표로 확정한다.
        if (session.isVoteDeadlinePassed ||
            session.isVoteCutoffPassed ||
            (allVoted && (decided || session.voteDeadline == null))) {
          await _finishVoting(session.id, members);
        }
      case GroupStatus.confirmed:
      case GroupStatus.cancelled:
        break;
    }
  }

  /// 이번 라운드 투표 집계 (투표한 사람 수, 가장 많은 '괜찮아요' 수, '다 별로예요' 수)
  ({int voted, int bestApprovals, int noneCount}) _tally(
    GroupSession session,
    List<GroupMember> members,
  ) {
    final approvals = <String, int>{};
    var voted = 0;
    var noneCount = 0;
    for (final member in members) {
      final votes = member.votesIn(session.round);
      if (votes == null) continue;
      voted++;
      if (votes.contains(voteNone)) {
        noneCount++;
        continue;
      }
      for (final id in votes) {
        approvals[id] = (approvals[id] ?? 0) + 1;
      }
    }
    final best = approvals.values.fold(0, (a, b) => a > b ? a : b);
    return (voted: voted, bestApprovals: best, noneCount: noneCount);
  }

  /// 새 후보를 냈을 때의 투표 마감.
  /// 방장이 정한 마감을 쓰되, 이미 지났거나 10분도 안 남았으면 자동(1시간)으로 준다.
  /// 방장이 투표 마감을 껐으면 null.
  DateTime? _voteDeadlineFor(GroupSession session) {
    if (!session.voteDeadlineEnabled) return null;
    final hostDeadline = session.voteDeadline;
    final minimum = DateTime.now().add(const Duration(minutes: 10));
    final deadline = hostDeadline != null && hostDeadline.isAfter(minimum)
        ? hostDeadline
        : voteDeadline(session.meetingStart);

    // 강제 마감(약속 30분 전)보다 늦을 수 없다.
    final cutoff = voteCutoffFor(session.meetingStart);
    return deadline.isAfter(cutoff) ? cutoff : deadline;
  }

  /// '괜찮아요' 투표 제출: 괜찮은 후보 id 여러 개, 또는 [[voteNone]]('다 별로예요').
  /// 마감 전까지 다시 제출해서 바꿀 수 있다.
  Future<void> submitVotes({
    required String sessionId,
    required int round,
    required List<String> choices,
  }) async {
    if (choices.isEmpty) {
      throw Exception('괜찮은 코스를 하나 이상 골라 주세요.');
    }
    final user = await ensureSignedIn();
    await _members.doc(GroupMember.docId(sessionId, user.uid)).update({
      'votes': choices,
      'voteRound': round,
    });
  }

  Future<List<GroupSurveyAnswer>> _loadAnswers(String sessionId) async {
    final snapshot = await _firestore
        .collection('group_preferences')
        .where('sessionId', isEqualTo: sessionId)
        .get();

    return snapshot.docs.map((doc) {
      final data = doc.data();
      return GroupSurveyAnswer(
        userId: data['userId']?.toString() ?? '',
        preferences: UserPreferences.fromMap(data),
        note: data['note']?.toString() ?? '',
      );
    }).toList();
  }

  /// 상태를 [from] → generating 으로 잠근 앱만 후보를 만든다.
  Future<void> _generateCandidates(
    String sessionId, {
    required GroupStatus from,
    List<String> excludePlaceIds = const [],
  }) async {
    final ref = _sessions.doc(sessionId);

    final locked = await _firestore.runTransaction<bool>((transaction) async {
      final doc = await transaction.get(ref);
      final current = GroupSession.fromDoc(doc);
      if (current.status != from) return false;

      if (from == GroupStatus.generating) {
        // 2분 넘게 멈춰 있을 때만 이어받는다.
        final startedAt = doc.data()?['generatingAt'];
        if (startedAt is Timestamp &&
            DateTime.now().difference(startedAt.toDate()) <
                const Duration(minutes: 2)) {
          return false;
        }
      }

      transaction.update(ref, {
        'status': GroupStatus.generating.name,
        'generatingAt': FieldValue.serverTimestamp(),
        if (excludePlaceIds.isNotEmpty)
          'excludedPlaceIds': FieldValue.arrayUnion(excludePlaceIds),
      });
      return true;
    });

    if (!locked) return;

    final session = GroupSession.fromDoc(await ref.get());

    try {
      final memberDocs =
          await _members.where('sessionId', isEqualTo: sessionId).get();
      final candidates = await GroupRecommendService().buildCandidates(
        session: session,
        answers: await _loadAnswers(sessionId),
        nicknames: {
          for (final doc in memberDocs.docs)
            GroupMember.fromMap(doc.data()).userId:
                GroupMember.fromMap(doc.data()).nickname,
        },
      );

      await ref.update({
        'status': GroupStatus.voting.name,
        'candidates': candidates.map((c) => c.toMap()).toList(),
        'round': session.round + 1,
        'voteDeadline': _voteDeadlineFor(session) == null
            ? null
            : Timestamp.fromDate(_voteDeadlineFor(session)!),
      });
    } catch (e) {
      // 실패하면 원래 상태로 돌려서 다시 시도할 수 있게 한다.
      final restore =
          from == GroupStatus.voting ? GroupStatus.voting : GroupStatus.collecting;
      await ref.update({'status': restore.name});
      rethrow;
    }
  }

  /// 투표 결과 처리 ('괜찮아요' 승인 투표)
  /// - '다 별로예요'가 가장 많이 선택된 후보보다 많으면 새 후보
  /// - 아니면 아래 순서로 하나를 정한다
  ///   1. '괜찮아요' 수  2. 주인공이 괜찮다고 한 코스  3. 최저 만족도  4. 알고리즘 점수  5. 추천 순서(A→C)
  Future<void> _finishVoting(String sessionId, List<GroupMember> members) async {
    final ref = _sessions.doc(sessionId);
    final session = GroupSession.fromDoc(await ref.get());
    if (session.status != GroupStatus.voting || session.candidates.isEmpty) {
      return;
    }

    final approvals = <String, int>{};
    var noneCount = 0;
    List<String> honoreeVotes = const [];

    for (final member in members) {
      final votes = member.votesIn(session.round);
      if (votes == null) continue;
      if (votes.contains(voteNone)) {
        noneCount++;
        continue;
      }
      for (final id in votes) {
        approvals[id] = (approvals[id] ?? 0) + 1;
      }
      if (member.userId == session.honoreeId) honoreeVotes = votes;
    }

    double minSatisfaction(GroupCandidate c) => c.satisfaction.values.isEmpty
        ? 0
        : c.satisfaction.values.reduce((a, b) => a < b ? a : b);

    // 기준별 비교값 (클수록 우선). 마지막은 추천 순서(앞일수록 우선).
    final criteria = <num Function(GroupCandidate)>[
      (c) => approvals[c.id] ?? 0,
      (c) => honoreeVotes.contains(c.id) ? 1 : 0,
      minSatisfaction,
      (c) => c.score,
      (c) => -session.candidates.indexOf(c),
    ];
    const reasons = [
      null,
      '오늘의 주인공이 고른',
      '아무도 크게 아쉽지 않은',
      '모두의 취향이 더 잘 맞는',
      '추천 순위가 더 높은',
    ];

    final ranked = List.of(session.candidates)
      ..sort((a, b) {
        for (final criterion in criteria) {
          final diff = criterion(b).compareTo(criterion(a));
          if (diff != 0) return diff;
        }
        return 0;
      });
    final best = ranked.first;

    // 강제 마감이 지났으면 다시 추천하지 않고 지금 후보 중에서 정한다.
    if (session.isVoteCutoffPassed) {
      final noVotes = approvals.isEmpty && noneCount == 0;
      final tied = ranked.length > 1 &&
          (approvals[best.id] ?? 0) == (approvals[ranked[1].id] ?? 0);
      String? reason;
      if (noVotes) {
        reason = '약속 30분 전까지 투표가 없어서, 모두의 취향에 가장 잘 맞는 ${best.id} 코스로 정했어요';
      } else if (noneCount > (approvals[best.id] ?? 0) || tied) {
        reason = '약속 30분 전이라 다시 추천하지 않고, 지금 후보 중 ${best.id} 코스로 정했어요';
      }
      await _confirm(session, best, members, reason: reason);
      return;
    }

    if (noneCount > (approvals[best.id] ?? 0)) {
      try {
        await _generateCandidates(
          sessionId,
          from: GroupStatus.voting,
          excludePlaceIds: [
            for (final candidate in session.candidates)
              for (final stop in candidate.stops) stop.placeId,
          ],
        );
        return;
      } on NoCandidatesException {
        // 근처에 더 추천할 곳이 없으면 재추천을 반복하지 않고, 지금 후보 중에서 정한다.
        // (실패한 재추천이 상태를 투표 중으로 되돌려 두었으므로 그대로 확정할 수 있다)
        await _confirm(
          session,
          best,
          members,
          reason: '근처에 새로 추천할 곳이 더 없어서, 지금 후보 중 가장 많이 고른 ${best.id} 코스로 정했어요',
        );
        return;
      }
    }

    // 1등과 2등이 '괜찮아요' 수가 같았다면, 어떤 기준으로 갈렸는지 알려준다.
    String? reason;
    if (ranked.length > 1) {
      final runnerUp = ranked[1];
      for (var i = 0; i < criteria.length; i++) {
        if (criteria[i](best) != criteria[i](runnerUp)) {
          final label = reasons[i];
          if (label != null) {
            reason = '같은 표라서, $label ${best.id} 코스로 정했어요';
          }
          break;
        }
      }
    }

    await _confirm(session, best, members, reason: reason);
  }

  /// 확정: 코스를 저장하고 참여자 전원의 일정에 등록한다. (한 트랜잭션)
  Future<void> _confirm(
    GroupSession session,
    GroupCandidate winner,
    List<GroupMember> members, {
    String? reason,
  }) async {
    final ref = _sessions.doc(session.id);
    final courseRef = _firestore.collection('courses').doc();
    final start = session.startTime;
    final endMinutes =
        start.hour * 60 + start.minute + session.durationHours * 60;
    final endTime = TimeOfDay(
      hour: (endMinutes ~/ 60) % 24,
      minute: endMinutes % 60,
    );
    final date = Timestamp.fromDate(session.date);

    await _firestore.runTransaction((transaction) async {
      final doc = await transaction.get(ref);
      final current = GroupSession.fromDoc(doc);
      if (current.status != GroupStatus.voting ||
          current.round != session.round) {
        return;
      }

      transaction.set(courseRef, {
        'userId': session.hostId,
        'mode': FlowMode.friends.name,
        'groupSessionId': session.id,
        'withWhom': members.map((m) => m.nickname).toList(),
        // 일정 화면에서 '나'를 빼고 다른 참여자만 이름으로 보여주기 위해 uid도 함께 저장
        'participants': [
          for (final m in members) {'userId': m.userId, 'nickname': m.nickname},
        ],
        'situation': session.situation,
        'meetingLocation': session.meetingLocation?.toMap(),
        'meetingDate': date,
        'startTime': _formatTime(start),
        'durationHours': session.durationHours,
        'headerTitle': winner.title,
        'estimatedDuration': '${session.durationHours}시간',
        'createdAt': FieldValue.serverTimestamp(),
      });

      for (final stop in winner.stops) {
        transaction.set(_firestore.collection('course_places').doc(), {
          'userId': session.hostId,
          'courseId': courseRef.id,
          'category': stop.category,
          'timeRange': stop.timeRange,
          'name': stop.name,
          'info': stop.info,
          'x': stop.x,
          'y': stop.y,
          'placeUrl': stop.placeUrl,
          // AI가 쓴 추천 이유 (일정 상세에 보인다)
          'reason': stop.reason,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }

      for (final member in members) {
        transaction.set(_firestore.collection('schedules').doc(), {
          'userId': member.userId,
          'courseId': courseRef.id,
          'date': date,
          'startTime': _formatTime(start),
          'endTime': _formatTime(endTime),
          'createdAt': FieldValue.serverTimestamp(),
        });
      }

      transaction.update(ref, {
        'status': GroupStatus.confirmed.name,
        'confirmedCandidateId': winner.id,
        'confirmReason': reason,
        'courseId': courseRef.id,
      });
    });
  }

  static bool _isClosed(GroupSession session) =>
      session.status == GroupStatus.confirmed ||
      session.status == GroupStatus.cancelled ||
      session.isPast;

  /// 강제 마감까지 아무도 응답하지 않은 모임을 취소한다. (설문 중일 때만)
  Future<void> _cancel(String sessionId) {
    final ref = _sessions.doc(sessionId);
    return _firestore.runTransaction((transaction) async {
      final doc = await transaction.get(ref);
      if (GroupSession.fromDoc(doc).status != GroupStatus.collecting) return;
      transaction.update(ref, {
        'status': GroupStatus.cancelled.name,
        'cancelledAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// 방장: 주인공 지정/해제 (null이면 해제)
  Future<void> setHonoree(String sessionId, String? userId) {
    return _sessions.doc(sessionId).update({'honoreeId': userId});
  }

  Future<void> _addMember({
    required String sessionId,
    required String userId,
    required String nickname,
    required bool isHost,
  }) {
    final ref = _members.doc(GroupMember.docId(sessionId, userId));

    return _firestore.runTransaction((transaction) async {
      final existing = await transaction.get(ref);

      if (existing.exists) {
        transaction.update(ref, {'nickname': nickname.trim()});
        return;
      }

      transaction.set(ref, {
        'sessionId': sessionId,
        'userId': userId,
        'nickname': nickname.trim(),
        'isHost': isHost,
        'status': 'joined',
        'isCompleted': false,
        'joinedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// 헷갈리는 문자(0/O, 1/I/L)를 뺀 6자리 코드
  Future<String> _uniqueInviteCode() async {
    const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
    final random = Random.secure();

    for (var attempt = 0; attempt < 5; attempt++) {
      final code = List.generate(
        6,
        (_) => alphabet[random.nextInt(alphabet.length)],
      ).join();

      final existing =
          await _sessions.where('inviteCode', isEqualTo: code).limit(1).get();
      if (existing.docs.isEmpty) return code;
    }

    throw Exception('초대 코드를 만들지 못했어요. 다시 시도해 주세요.');
  }

  String _formatTime(TimeOfDay time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
}
