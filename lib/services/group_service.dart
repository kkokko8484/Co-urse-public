import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../data/survey_values.dart';
import '../models/group.dart';
import '../models/group_opinion.dart';
import '../models/group_reservation.dart';
import '../models/models.dart';
import 'auth_stream.dart';
import 'course_api_service.dart';
import 'ride_legs.dart';
import 'course_title.dart';
import 'group_consensus.dart';
import 'group_recommend_service.dart';
import 'member_profile.dart';
import 'reservation_hint.dart';
import 'restore_codec.dart';
import '../utils/kst.dart';

/// 모임 관련 오류를 사용자에게 보여줄 문장으로 바꾼다.
/// 2026-11-24 버그 점검 H11: Firebase 오류는 종류(code)별 한국어 안내로, 영어 원문은 보여 주지 않는다.
String groupErrorMessage(Object e) {
  if (e is FirebaseAuthException) {
    debugPrint('로그인 오류: ${e.code} ${e.message}');
    if (e.code == 'operation-not-allowed' || e.code == 'admin-restricted-operation') {
      return 'Firebase 콘솔에서 익명 로그인을 켜야 가입 없이 참여할 수 있어요. (${e.code})';
    }
    if (e.code == 'network-request-failed') return '인터넷 연결이 불안정해요. 연결을 확인하고 다시 시도해 주세요.';
    return '로그인하지 못했어요. 잠시 후 다시 시도해 주세요.';
  }
  if (e is FirebaseException) {
    debugPrint('Firestore 오류: ${e.code} ${e.message}');
    return switch (e.code) {
      'permission-denied' => '권한이 없어서 하지 못했어요. 모임에 참여 중인지 확인해 주세요.',
      'unavailable' => '인터넷 연결이 불안정해요. 연결을 확인하고 다시 시도해 주세요.',
      'deadline-exceeded' => '응답이 너무 늦어요. 인터넷 연결을 확인하고 다시 시도해 주세요.',
      'not-found' => '모임을 찾을 수 없어요. 방장이 모임을 삭제했을 수 있어요.',
      'aborted' || 'failed-precondition' => '다른 사람과 동시에 바꾸는 중이었어요. 잠시 후 다시 시도해 주세요.',
      'resource-exhausted' => '요청이 너무 많아요. 잠시 후 다시 시도해 주세요.',
      'unauthenticated' => '로그인이 풀렸어요. 다시 로그인해 주세요.',
      'cancelled' => '요청이 취소됐어요. 다시 시도해 주세요.',
      _ => '문제가 생겼어요. 잠시 후 다시 시도해 주세요.',
    };
  }
  if (e is TimeoutException) return '응답이 너무 늦어요. 인터넷 연결을 확인하고 다시 시도해 주세요.';
  final text = e.toString();
  if (text.startsWith('Exception: ')) return text.substring(11);
  // 한국어로 쓴 안내(예: NoCandidatesException)는 그대로, 그 밖의 영어 원문은 숨긴다.
  if (RegExp('[가-힣]').hasMatch(text)) return text;
  debugPrint('모임 오류: $text');
  return '문제가 생겼어요. 잠시 후 다시 시도해 주세요.';
}

/// 응답을 모으는 모임이 지금 어떻게 되는지 (GroupService.surveyStep, 2026-11-25 사용 테스트 G7·G11)
/// - waiting: 더 기다림
/// - everyoneResponded: 모두 응답해서 후보 만들기 시작
/// - deadlinePassed: 방장 응답 마감이 지나 응답한 사람(2명 이상) 기준으로 시작
/// - forcedEnd: 강제 마감이 지나 응답한 사람 기준으로 시작
/// - cancel: 강제 마감까지 아무도 응답하지 않아 취소
enum SurveyStep { waiting, everyoneResponded, deadlinePassed, forcedEnd, cancel }

/// 투표 중인 모임을 지금 어떻게 할지: 기다림 / 투표를 끝냄(확정 또는 새 후보) / "과반이 없어요" 남기기
/// ([GroupService.votingAction])
enum VotingAction { wait, finish, markStalled }

/// 의견을 받는 모임(GroupSession.opinionFlow)을 지금 어떻게 할지: 기다림 / 의견을 합쳐 확정 ([GroupService.opinionAction])
enum OpinionAction { wait, finish }

/// 2026-11-24 버그 점검 M18: 마감 시각 + 알맞은 조사 (분이 있으면 "20:30으로", 정각이면 "20:00로" = 스무 시로)
String deadlineWithRo(DateTime t, {DateTime? now}) =>
    '${formatDeadlineShort(t, now: now)}${t.minute == 0 ? '로' : '으로'}';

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

/// 모임 날짜만: 11월 20일 (금)
String formatGroupDate(DateTime date) {
  const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
  return '${date.month}월 ${date.day}일 (${weekdays[date.weekday - 1]})';
}

/// 모임 시간만: 18:00 ~ 22:00 (자정을 넘기면 22:30 ~ 다음 날 02:30)
String formatGroupTimeRange(TimeOfDay start, int durationHours) {
  final startMinutes = start.hour * 60 + start.minute;
  final endMinutes = startMinutes + durationHours * 60;

  String hm(int minutes) {
    final m = minutes % (24 * 60);
    return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  }

  final nextDay = endMinutes >= 24 * 60 ? '다음 날 ' : '';
  return '${hm(startMinutes)} ~ $nextDay${hm(endMinutes)}';
}

/// 마감을 지금 기준으로 짧게: 오늘 20:19 / 내일 09:00 / 어제 20:19 / 11/20(금) 20:19
/// [now]는 테스트용 (없으면 지금 한국 시각)
String formatDeadlineShort(DateTime deadline, {DateTime? now}) {
  const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
  final today = now ?? Kst.now();
  // 날짜만 비교한다. UTC로 만들어 폰 시간대의 서머타임에 흔들리지 않게 한다.
  final days = DateTime.utc(deadline.year, deadline.month, deadline.day)
      .difference(DateTime.utc(today.year, today.month, today.day))
      .inDays;
  final hm = '${deadline.hour.toString().padLeft(2, '0')}:${deadline.minute.toString().padLeft(2, '0')}';
  return switch (days) {
    0 => '오늘 $hm',
    1 => '내일 $hm',
    -1 => '어제 $hm',
    _ => '${deadline.month}/${deadline.day}(${weekdays[deadline.weekday - 1]}) $hm',
  };
}

/// 친구들과 함께 만드는 모임: 방 만들기, 초대 코드 참여, 대기실 실시간 조회.
class GroupService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  CollectionReference<Map<String, dynamic>> get _sessions =>
      _firestore.collection('group_sessions');
  /// 초대 코드 → 모임 id (2026-12-08 보안 점검: 모임 목록을 막고, 초대 코드를 아는 사람만 모임을 찾게 한다.
  /// 문서 id = 초대 코드, 내용은 sessionId·hostId. 규칙은 id로 읽기만 허용한다)
  CollectionReference<Map<String, dynamic>> get _inviteCodes =>
      _firestore.collection('invite_codes');

  CollectionReference<Map<String, dynamic>> get _members =>
      _firestore.collection('group_members');

  String? get currentUserId => _auth.currentUser?.uid;

  /// 2026-11-24 버그 점검 H11: 모임 화면에서 기다리는 저장·조회의 시간 제한.
  /// (Firestore 저장은 서버가 받을 때까지 끝나지 않아서, 와이파이가 끊기면 버튼이 끝없이 돌았다)
  static const writeTimeout = Duration(seconds: 15);

  /// [future]가 [writeTimeout] 안에 안 끝나면 TimeoutException (groupErrorMessage가 한국어로 바꾼다)
  static Future<T> _timed<T>(Future<T> future) => future.timeout(writeTimeout);

  /// 시간 제한이 있는 트랜잭션. 트랜잭션은 끊긴 상태에서 쌓아 두지 않고 실패해서, 나중에 몰래 저장되지 않는다.
  /// (Firestore 쪽 제한이 늦게 걸려도 앱이 기다리지 않게 조금 더 긴 제한을 한 번 더 건다)
  Future<T> _transaction<T>(Future<T> Function(Transaction transaction) handler) => _firestore
      .runTransaction<T>(handler, timeout: writeTimeout)
      .timeout(writeTimeout + const Duration(seconds: 5));

  /// 로그인하지 않았으면 익명 로그인한다. (친구는 가입 없이 참여)
  /// 나중에 회원가입하면 같은 uid로 연결되어 모임 기록이 이어진다.
  Future<User> ensureSignedIn() async {
    final user = _auth.currentUser;
    if (user != null) return user;

    final credential = await _auth.signInAnonymously();
    return credential.user!;
  }

  /// 회원이면 저장된 이름 (모임 만들기·참여에서 내 이름으로 쓴다)
  Future<String?> savedNickname() async {
    final user = _auth.currentUser;
    if (user == null || user.isAnonymous) return null;

    final doc = await _timed(_firestore.collection('users').doc(user.uid).get());
    // 가입할 때 적은 실명. 모임에서는 이 이름으로 보인다 (member_profile.dart)
    return displayNameOf(doc.data()) ?? user.displayName;
  }

  // ── 응답·투표 마감 (2026-11-25 사용 테스트 G7, 피드백 "약속 당일 마감은 너무 빡빡함") ──
  // 방장이 고를 때 막는 건 순서뿐: 응답 마감 < 투표 마감 < 약속 시각, 사이는 10분 이상.
  // 기본값은 약속까지 남은 시간에 맞춰 넉넉하게 주고(defaultDeadlines), 방장이 바꿀 수 있다.
  // '약속 1시간 30분 전'(설문, GroupSession.surveyCutoff)·'약속 30분 전'(투표, voteCutoffFor)은 방장이 마감을 껐을 때
  // 저절로 진행시키는 안전장치로만 쓴다. 방장이 그보다 늦은 마감을 골랐으면 그 마감이 먼저다 (surveyForcedEnd·voteForcedEnd).

  /// 마감끼리, 투표 마감과 약속 사이의 최소 간격
  static const deadlineGap = Duration(minutes: 10);

  /// 응답 마감 기본값의 최소 응답 시간 (약속이 하루 안일 때)
  static const minSurveyWait = Duration(minutes: 20);

  /// 투표 마감 기본값의 투표 시간 범위
  static const minVoteWindow = Duration(minutes: 30);
  static const maxVoteWindow = Duration(hours: 24);

  /// 투표 안전장치가 약속보다 얼마나 앞인지 (voteCutoffFor: 약속 30분 전)
  static final Duration _voteSafetyLead = DateTime(2000).difference(voteCutoffFor(DateTime(2000)));

  /// 방장이 고를 수 있는 가장 늦은 투표 마감: 약속 10분 전
  /// [since]: 지금 약속을 정하는 때. 약속까지 40분이 안 남았으면 '정한 때 + 30분'까지 (deadlineAnchorFor)
  static DateTime voteLatest(DateTime meetingStart, {DateTime? since}) =>
      deadlineAnchorFor(meetingStart, since: since).subtract(deadlineGap);

  /// 가장 늦은 응답 마감이 약속보다 얼마나 앞인지. 투표 마감이 들어갈 자리를 남긴다.
  /// 투표 마감을 켰으면 20분(투표 마감 10분 + 10분), 껐으면 40분(투표 안전장치 30분 + 10분)
  static Duration surveyLatestLead({bool voteOn = true}) => (voteOn ? deadlineGap : _voteSafetyLead) + deadlineGap;

  /// 방장이 고를 수 있는 가장 늦은 응답 마감 (투표 마감을 켰으면 약속 20분 전, 껐으면 40분 전)
  static DateTime surveyLatest(DateTime meetingStart, {bool voteOn = true, DateTime? since}) =>
      deadlineAnchorFor(meetingStart, since: since).subtract(surveyLatestLead(voteOn: voteOn));

  /// 응답·투표 마감 기본값 (방장이 바꿀 수 있음). 모임 만들기와 대기실 '약속 정보 수정'이 같이 쓴다.
  /// - 응답 마감: 약속까지 3일 넘게 남으면 지금+24시간, 1~3일이면 지금+12시간, 하루 안이면 남은 시간의 1/3 (최소 20분)
  /// - 투표 마감: 응답 마감과 약속 사이의 대략 중간 (투표 시간 30분~24시간, defaultVoteDeadline)
  /// - 10분 단위로 올리고, 밤(0~8시)에 걸리면 아침 9시로 미룬다 (순서를 지킬 수 있을 때만)
  /// - 둘 다 순서 규칙 안: 응답 마감은 [surveyLatest]까지, 투표 마감은 응답 마감 10분 뒤 ~ 약속 10분 전
  /// 예: 수 00:42에 토 18:00 약속 → 응답 목 09:00, 투표 금 09:00 (전에는 토 16:00·16:30)
  ///     16:00에 20:00 약속 → 응답 17:20, 투표 18:40 / 19:00에 20:00 약속 → 응답 19:20, 투표 19:50
  static ({DateTime survey, DateTime vote}) defaultDeadlines(
    DateTime meetingStart, {
    DateTime? now,
    bool voteOn = true,
  }) {
    final today = now ?? Kst.now();
    // 2026-12-09: 약속까지 40분이 안 남았으면 40분 남은 약속처럼 (응답 20분 → 의견 10분, 약속 시각을 조금 넘길 수 있다).
    // 30분도 안 남은 번개 모임은 마감 없이 방장이 마친다 (화면이 마감 칸을 감춘다)
    meetingStart = deadlineAnchorFor(meetingStart, since: today);
    final left = meetingStart.difference(today);
    final Duration wait;
    if (left > const Duration(days: 3)) {
      wait = const Duration(hours: 24);
    } else if (left > const Duration(days: 1)) {
      wait = const Duration(hours: 12);
    } else {
      final third = left ~/ 3;
      wait = third < minSurveyWait ? minSurveyWait : third;
    }
    var survey = _niceTime(today.add(wait), surveyLatest(meetingStart, voteOn: voteOn));
    final vote = defaultVoteDeadline(survey, meetingStart);
    // 약속이 아주 가까워 투표 시간이 10분도 안 남으면 응답 마감을 당긴다 (순서 규칙이 먼저)
    if (vote.isBefore(survey.add(deadlineGap))) survey = vote.subtract(deadlineGap);
    return (survey: survey, vote: vote);
  }

  /// 응답 마감 기본값 ([defaultDeadlines]의 응답 마감)
  static DateTime surveyDeadline(DateTime meetingStart, {DateTime? now, bool voteOn = true}) =>
      defaultDeadlines(meetingStart, now: now, voteOn: voteOn).survey;

  /// 대기실 [수정]에서 투표 마감을 다시 켤 때의 기본값: 지금부터 투표를 시작한다고 보고 정한다
  static DateTime voteDeadline(DateTime meetingStart) {
    final now = Kst.now();
    return defaultVoteDeadline(now, meetingStart, since: now);
  }

  /// 기본 마감 시각을 보기 좋게: 10분 단위로 올리고, 밤(0시~8시 전)에 걸리면 아침 9시로 미룬다. [latest]는 넘지 않는다.
  static DateTime _niceTime(DateTime t, DateTime latest) {
    var nice = DateTime(t.year, t.month, t.day, t.hour, t.minute - t.minute % 10);
    if (nice.isBefore(t)) nice = nice.add(const Duration(minutes: 10));
    if (nice.hour < 8) {
      final morning = DateTime(nice.year, nice.month, nice.day, 9);
      if (!morning.isAfter(latest)) nice = morning;
    }
    return nice.isAfter(latest) ? latest : nice;
  }

  /// 번개 모임처럼 저절로 끝나지 않는 단계의 '마감' (오지 않는 먼 날)
  static final DateTime noAutoEnd = DateTime(9999);

  /// 설문을 저절로 마치는 시각 (2026-11-25 사용 테스트 G7).
  /// 방장이 정한 응답 마감이 안전장치(약속 1시간 30분 전, 가까운 약속은 정한 뒤 조금 더: GroupSession.surveyCutoff, H6)보다
  /// 늦으면 그 마감, 아니면 안전장치. 마감을 끈 모임은 안전장치. (늦은 마감을 골라도 안전장치가 먼저 끝내지 않게)
  /// 방장 마감이 더 이르면 지금처럼: 마감 뒤 2명 이상이면 진행, 1명뿐이면 안전장치까지 한 명을 더 기다린다.
  static DateTime surveyForcedEnd(GroupSession session) {
    // 2026-12-09 번개 모임은 저절로 끝나지 않는다 (모두 응답하거나 방장이 마친다)
    if (session.isFlash) return noAutoEnd;
    final cutoff = session.surveyCutoff;
    final deadline = session.deadline;
    return deadline != null && deadline.isAfter(cutoff) ? deadline : cutoff;
  }

  /// 강제 마감까지 아무도 응답하지 않았을 때 취소해도 되는지 (GroupSession.canCancelForNoResponse와 같은 기준, H6).
  /// 강제 마감이 약속 시각을 정한 때보다 앞이면(응답할 시간이 없었음) 취소하지 않는다.
  static bool canCancelForNoResponse(GroupSession session) {
    final since = session.scheduleSetAt;
    return since != null && surveyForcedEnd(session).isAfter(since);
  }

  /// 투표를 저절로 마치는 시각 (G7): 방장이 정한 투표 마감, 껐으면 안전장치(약속 30분 전)
  static DateTime voteForcedEnd(GroupSession session) {
    if (session.isFlash) return noAutoEnd;
    final deadline = session.voteDeadlineEnabled ? session.voteDeadline : null;
    return deadline ?? voteCutoffFor(session.deadlineAnchor);
  }

  /// 응답을 모으는 모임이 지금 어떻게 되는지 (2026-11-25 사용 테스트 G7·G11).
  /// 자동 진행(advanceIfReady)과 설문 제출 안내가 같은 기준을 쓴다.
  /// - 강제 마감(surveyForcedEnd)이 지났는데 아무도 응답하지 않았으면 취소 (취소해도 될 때만, 아니면 기다림)
  /// - 예상 인원만큼 응답했고 들어온 사람이 모두 응답 → 바로 진행
  /// - 방장 마감이 지났고 2명 이상 응답 → 응답한 사람 기준으로 진행
  /// - 강제 마감이 지났으면 한 명이라도 응답한 사람 기준으로 진행
  static SurveyStep surveyStep(GroupSession session, List<GroupMember> members, {DateTime? now}) {
    if (members.isEmpty) return SurveyStep.waiting;
    final today = now ?? Kst.now();
    final responded = members.where((m) => m.isCompleted).length;
    final forced = today.isAfter(surveyForcedEnd(session));
    if (forced && responded == 0) {
      return canCancelForNoResponse(session) ? SurveyStep.cancel : SurveyStep.waiting;
    }
    if (responded >= session.expectedCount && responded == members.length) {
      return SurveyStep.everyoneResponded;
    }
    final deadline = session.deadline;
    if (deadline != null && today.isAfter(deadline) && responded >= 2) return SurveyStep.deadlinePassed;
    if (forced) return SurveyStep.forcedEnd;
    return SurveyStep.waiting;
  }

  /// 2026-11-24 버그 점검 H6: [meetingStart]로 모임을 만들거나 약속을 바꿔도 되는지. 안 되면 안내 문구, 되면 null.
  /// 2026-12-09: 지난 시각만 막는다. 약속까지 40분이 안 남았으면 번개 모임으로 만든다 (deadlineAnchorFor)
  static String? meetingStartProblem(DateTime meetingStart, {DateTime? now}) {
    if (meetingStart.isBefore(now ?? Kst.now())) return '약속 시간이 이미 지났어요. 약속 시간을 바꿔 주세요.';
    return null;
  }

  /// 번개 모임 안내 (만들기·약속 바꾸기 화면). 번개가 아니면 null.
  static String? flashNotice(DateTime meetingStart, {DateTime? now}) =>
      isFlashMeeting(meetingStart, since: now ?? Kst.now())
          ? '약속까지 ${GroupSession.flashLeadTime.inMinutes}분이 안 남은 번개 모임이에요. 마감 시간 없이, 모두 응답하거나 방장이 [마치기]를 누르면 다음으로 넘어가요.'
          : null;

  /// 투표 마감이 응답 마감에 너무 붙었을 때 안내 (G7: 사이는 10분 이상)
  static final String voteOrderProblem = '의견 마감은 응답 마감보다 ${deadlineGap.inMinutes}분 이상 뒤로 골라 주세요.';

  /// 2026-11-24 버그 점검 M17·M19: 응답·투표 마감이 지금 고를 수 있는 범위인지. 문제가 있으면 안내 문구, 없으면 null.
  /// [survey]·[vote]가 null이면 꺼 둔 것(또는 확인하지 않을 것). [voteOn]: 투표 마감을 켰는지 (응답 마감의 끝이 달라진다)
  /// 2026-11-25 사용 테스트 G7: 막는 건 순서뿐. 응답 마감은 지금 뒤 ~ [surveyLatest], 투표 마감은 응답 마감 10분 뒤 ~ 약속 10분 전.
  /// (전에는 응답은 약속 1시간 30분 전, 투표는 30분 전까지만 고를 수 있었다)
  static String? deadlineProblem({
    required DateTime meetingStart,
    DateTime? survey,
    DateTime? vote,
    bool voteOn = true,
    DateTime? now,
  }) {
    final today = now ?? Kst.now();
    // 번개 모임(약속까지 40분 안)은 지금 + 50분을 약속처럼 보고 잰다 (deadlineAnchorFor)
    meetingStart = deadlineAnchorFor(meetingStart, since: today);
    if (survey != null) {
      final latest = surveyLatest(meetingStart, voteOn: voteOn);
      if (!latest.isAfter(today)) {
        return voteOn
            ? '약속이 가까워 응답 마감을 고를 시간이 없어요. 응답 마감을 끄거나 약속 시간을 바꿔 주세요.'
            : '의견 마감을 끄면 응답 마감을 고를 시간이 없어요. 의견 마감을 켜거나 응답 마감을 꺼 주세요.';
      }
      if (!survey.isAfter(today)) return '응답 마감이 이미 지났어요. 다시 골라 주세요.';
      if (survey.isAfter(latest)) {
        final until = formatDeadlineShort(latest, now: today);
        return voteOn
            ? '의견을 낼 시간이 있어야 해서 응답 마감은 $until까지만 고를 수 있어요.'
            : '의견 마감을 끄면 약속 30분 전에 의견 받기가 끝나서, 응답 마감은 $until까지만 고를 수 있어요.';
      }
    }
    if (vote != null) {
      if (!vote.isAfter(today)) return '의견 마감이 이미 지났어요. 다시 골라 주세요.';
      if (survey != null && vote.isBefore(survey.add(deadlineGap))) return voteOrderProblem;
      final latest = voteLatest(meetingStart);
      if (vote.isAfter(latest)) {
        return '의견 마감은 ${formatDeadlineShort(latest, now: today)}까지만 고를 수 있어요.';
      }
    }
    return null;
  }

  /// 방 만들기. 만든 사람은 방장으로 참여자에 추가된다.
  /// [deadline]은 방장이 정한 설문 마감 (null이면 마감 없음)
  /// 걷는 시간·이동 방법·'어디까지'는 방장이 만나는 곳 화면에서 고른 [data] 값을 쓴다 (2026-12-05)
  Future<String> createSession({
    required CourseFlowData data,
    required String title,
    required String hostNickname,
    required int expectedCount,
    required DateTime? deadline,
    required DateTime? voteDeadline,
  }) async {
    final date = data.date ?? Kst.now();
    final meetingStart = DateTime(date.year, date.month, date.day, data.startTime.hour, data.startTime.minute);
    // 약속을 정한 때: 번개인지 가리는 시각과 저장하는 scheduleSetAt을 같게 (30분 경계에서 어긋나지 않게)
    final setAt = Kst.now();
    // 2026-12-09 번개 모임(약속까지 30분 안)은 마감 없이 방장이 마친다
    if (isFlashMeeting(meetingStart, since: setAt)) {
      deadline = null;
      voteDeadline = null;
    }
    // 2026-11-24 버그 점검 H6: 약속이 너무 가까우면 만들자마자 취소되지 않게 막는다. 지난 마감도 받지 않는다.
    final problem = meetingStartProblem(meetingStart, now: setAt) ??
        deadlineProblem(
          meetingStart: meetingStart,
          survey: deadline,
          vote: voteDeadline,
          voteOn: voteDeadline != null,
          now: setAt,
        );
    if (problem != null) throw Exception(problem);

    final user = await _timed(ensureSignedIn());
    final code = await _timed(_uniqueInviteCode());
    final ref = _sessions.doc();
    final memberRef = _members.doc(GroupMember.docId(ref.id, user.uid));

    // 2026-11-24 버그 점검 L9: 모임과 방장 참여 기록을 한 트랜잭션으로 (중간에 끊기면 둘 다 안 생긴다)
    // 2026-12-08: 초대 코드 문서도 같이. 아직 새 규칙이 안 올라간 서버면 그 문서만 빼고 다시 만든다.
    Future<void> create({required bool withInvite}) => _transaction((transaction) async {
      transaction.set(ref, _newSessionFields(
        hostId: user.uid,
        data: data,
        date: date,
        title: title,
        deadline: deadline,
        voteDeadline: voteDeadline,
        code: code,
        expectedCount: expectedCount,
        scheduleSetAt: setAt,
      ));
      transaction.set(memberRef, _newMemberFields(
        sessionId: ref.id,
        userId: user.uid,
        nickname: hostNickname,
        isHost: true,
        inviteCode: code,
      ));
      // 초대 코드로 모임을 찾는 문서 (같은 트랜잭션: 모임이 생기면 코드도 같이 생긴다)
      if (withInvite) {
        transaction.set(_inviteCodes.doc(code), {
          'sessionId': ref.id,
          'hostId': user.uid,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
    });
    try {
      await create(withInvite: true);
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      debugPrint('초대 코드 문서를 못 만듦 (예전 규칙), 모임만 만든다');
      await create(withInvite: false);
    }

    return ref.id;
  }

  /// 새 모임 문서
  Map<String, dynamic> _newSessionFields({
    required String hostId,
    required CourseFlowData data,
    required DateTime date,
    required String title,
    required DateTime? deadline,
    required DateTime? voteDeadline,
    required String code,
    required int expectedCount,
    required DateTime scheduleSetAt,
  }) {
    return {
      'hostId': hostId,
      'title': title.trim(),
      'status': GroupStatus.collecting.name,
      'situation': data.situation,
      // '기타' 상황에 방장이 적은 말 (AI가 코스를 짤 때 '기타' 대신 본다)
      'situationNote': data.situationNote,
      'date': Kst.timestamp(DateTime(date.year, date.month, date.day)),
      'startTime': _formatTime(data.startTime),
      'durationHours': data.durationHours,
      'meetingLocation': data.meetingLocation?.toMap(),
      // 탐색 '이 장소로 코스 짜기'로 고른 가게: 모임 코스에 꼭 넣는다 (1번, 2026-12-10)
      if (data.startPlace case final p?) 'startPlace': RestoreCodec.startPlaceMap(p),
      // 방장이 고른 코스 구성 (비어 있으면 식사 → 카페 → 활동).
      // 카페 종류는 2026-12-08부터 방장이 정하지 않고, 모두가 설문 카페 줄 옆에서 고른 것을 후보를 만들 때 합쳐 남긴다
      // (GroupRecommendService.cafeKindFor). 만들 때는 비워 둔다 (상관없음)
      'courseSlots': data.courseSlots,
      'cafeKind': null,
      // 방장이 정한 장소 사이 최대 도보 시간(분)과 이동 방법·'어디까지' (2026-12-05, 만나는 곳 화면)
      'maxWalkMinutes': data.maxWalkMinutes,
      'transportMode': data.transportMode.name,
      'reachMinutes': data.reachRange.minutes,
      'deadline': deadline == null ? null : Kst.timestamp(deadline),
      // 방장이 정한 투표 마감 (후보가 나올 때 적용, 늦었으면 기본값으로 다시. 꺼 두면 null)
      'voteDeadline': voteDeadline == null ? null : Kst.timestamp(voteDeadline),
      'voteDeadlineEnabled': voteDeadline != null,
      'inviteCode': code,
      'expectedCount': expectedCount,
      'honoreeId': null,
      'courseId': null,
      'createdAt': FieldValue.serverTimestamp(),
      // 2026-11-24 버그 점검 H6: 약속 시각을 정한 때 (설문 강제 마감 계산). 서버 시각이 채워지기 전에도
      // 읽을 수 있게 앱 시각으로 쓴다.
      'scheduleSetAt': Kst.timestamp(scheduleSetAt),
    };
  }

  /// 초대 코드로 참여. 이미 참여했으면 닉네임만 갱신하고 같은 방을 돌려준다.
  Future<String> joinByCode({
    required String code,
    required String nickname,
  }) async {
    final normalized = code.trim().toUpperCase();

    // 보안 규칙상 로그인(익명 포함)해야 모임을 찾을 수 있어서, 코드를 찾기 전에 로그인한다.
    final user = await _timed(ensureSignedIn());
    // 2026-11-24 버그 점검 H11: 끊긴 상태에서 기기에 남은 것만 보고 '못 찾음'이라고 하지 않게 서버에서 찾는다.
    // (서버에 못 가면 unavailable → "인터넷 연결이 불안정해요")
    // 2026-12-08 보안 점검: 모임 목록은 규칙으로 막았다. 초대 코드 문서(invite_codes/{코드})로 모임 id를 찾는다.
    final candidates = <GroupSession>[];
    final sessionId = await _sessionIdOfCode(normalized);
    if (sessionId is String && sessionId.isNotEmpty) {
      final doc = await _timed(_sessions.doc(sessionId).get(const GetOptions(source: Source.server)));
      if (doc.exists) candidates.add(GroupSession.fromDoc(doc));
    } else {
      candidates.addAll(await _legacyFindByCode(normalized));
    }
    // 확정·취소됐거나 약속 날짜가 지난 모임에는 들어갈 수 없다.
    candidates.removeWhere((session) => _isClosed(session) || session.inviteCode != normalized);

    if (candidates.isEmpty) {
      throw Exception('초대 코드를 찾을 수 없어요. 코드를 다시 확인해 주세요.');
    }

    final session = candidates.first;

    await _addMember(
      sessionId: session.id,
      userId: user.uid,
      nickname: nickname,
      isHost: session.isHost(user.uid),
      inviteCode: session.inviteCode,
    );

    return session.id;
  }

  /// 초대 코드 문서에서 모임 id (없거나 아직 새 규칙이 안 올라가 읽을 수 없으면 null)
  Future<String?> _sessionIdOfCode(String code) async {
    try {
      final invite = await _timed(_inviteCodes.doc(code).get(const GetOptions(source: Source.server)));
      final id = invite.data()?['sessionId'];
      return id is String && id.isNotEmpty ? id : null;
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  }

  /// 초대 코드 문서가 없는 예전 모임 (규칙을 올리기 전에 만든 모임, 서버에서 한 번 채운 뒤로는 없다).
  /// 새 규칙에서는 목록 읽기가 막혀서 못 찾은 것으로 본다.
  Future<List<GroupSession>> _legacyFindByCode(String code) async {
    try {
      final snapshot = await _timed(
        _sessions.where('inviteCode', isEqualTo: code).limit(1).get(const GetOptions(source: Source.server)),
      );
      return snapshot.docs.map(GroupSession.fromDoc).toList();
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return const [];
      rethrow;
    }
  }

  Stream<GroupSession?> watchSession(String sessionId) {
    return _sessions.doc(sessionId).snapshots().map(
          (doc) => doc.exists ? GroupSession.fromDoc(doc) : null,
        );
  }

  /// 모임 하나를 읽는다 (없으면 null). 서버에 못 가면 기기에 남은 것으로.
  Future<GroupSession?> loadSession(String sessionId) async {
    final doc = await _timed(_sessions.doc(sessionId).get());
    return doc.exists ? GroupSession.fromDoc(doc) : null;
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

  /// 내가 참여 중인 모임 (최신순). 취소됐거나 약속 날짜가 지난 모임은 뺀다.
  /// [includeConfirmed]: 확정된 모임도 약속 날짜가 지나기 전까지 넣는다 (2026-11-25 사용 테스트 G14: 모임 시트에서
  /// 방장이 지우거나 다시 열 수 있게). 기본은 확정 전 모임만 (회원 탈퇴 때 '나가기'로 정리할 모임, auth_service)
  Stream<List<GroupSession>> watchMySessions({bool includeConfirmed = false}) {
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

        return listedSessions(sessions.whereType<GroupSession>(), includeConfirmed: includeConfirmed);
      });
    });
  }

  /// 모임 목록에 넣을 모임과 순서 (2026-11-25 사용 테스트 G14)
  /// - 취소됐거나 약속 날짜가 지난 모임은 뺀다
  /// - 확정된 모임은 [includeConfirmed]일 때만 (약속 날짜가 지나기 전까지)
  /// - 진행 중인 모임을 먼저, 그 안에서는 약속 날짜가 늦은 순
  static List<GroupSession> listedSessions(Iterable<GroupSession> sessions, {bool includeConfirmed = false}) {
    bool listed(GroupSession s) =>
        !_isClosed(s) || (includeConfirmed && s.status == GroupStatus.confirmed && !s.isPast);
    int confirmedLast(GroupSession s) => s.status == GroupStatus.confirmed ? 1 : 0;
    return sessions.where(listed).toList()
      ..sort((a, b) {
        final byStatus = confirmedLast(a).compareTo(confirmedLast(b));
        return byStatus != 0 ? byStatus : b.date.compareTo(a.date);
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
    final ref = _sessions.doc(sessionId);
    final meetingStart = DateTime(date.year, date.month, date.day, startTime.hour, startTime.minute);
    return _transaction((transaction) async {
      final doc = await transaction.get(ref);
      if (!doc.exists) throw Exception('방장이 이 모임을 삭제했어요.');
      final session = GroupSession.fromDoc(doc);
      // 2026-11-24 버그 점검 H6: 약속 시각을 바꿀 때도 만들 때와 같은 규칙. 바꾼 때부터 응답 받을 시간을 다시 센다.
      final moved = session.meetingStart != meetingStart;
      // 번개인지 가리는 시각과 새 scheduleSetAt을 같게 (30분 경계에서 어긋나지 않게)
      final now = Kst.now();
      if (moved) {
        final problem = meetingStartProblem(meetingStart, now: now);
        if (problem != null) throw Exception(problem);
      }
      // 2026-12-09 번개 모임(약속까지 30분 안에 정함)은 마감 없이 방장이 마친다
      final flash = isFlashMeeting(meetingStart, since: moved ? now : session.scheduleSetAt);
      final survey = flash ? null : deadline;
      final vote = flash ? null : voteDeadline;
      transaction.update(ref, {
        'deadline': survey == null ? null : Kst.timestamp(survey),
        'voteDeadline': vote == null ? null : Kst.timestamp(vote),
        'voteDeadlineEnabled': vote != null,
        'date': Kst.timestamp(DateTime(date.year, date.month, date.day)),
        'startTime': _formatTime(startTime),
        'durationHours': durationHours,
        'meetingLocation': meetingLocation?.toMap(),
        'expectedCount': expectedCount,
        'updatedAt': FieldValue.serverTimestamp(),
        // 약속 시각을 정한 때가 없던 예전 모임은 지금을 남긴다.
        if (moved || session.scheduleSetAt == null) 'scheduleSetAt': Kst.timestamp(now),
      });
    });
  }

  /// 이 모임에 내가 제출한 취향 (없으면 null). 응답 수정 시 미리 채우기용.
  Future<GroupSurveyAnswer?> loadMyAnswer(String sessionId) async {
    final uid = currentUserId;
    if (uid == null) return null;

    final doc = await _timed(_firestore
        .collection('group_preferences')
        .doc(GroupMember.docId(sessionId, uid))
        .get());
    final data = doc.data();
    if (data == null) return null;

    return GroupSurveyAnswer(
      preferences: UserPreferences.fromMap(data),
      note: data['note']?.toString() ?? '',
      slotRanks: GroupSurveyAnswer.slotRanksFrom(data['slotRanks']),
    );
  }

  /// 설문 제출: 멤버별 취향을 저장하고 참여자 상태를 '응답 완료'로 바꾼다.
  /// 모임 취향은 '내 취향'(UserPreferences)과 같은 형식으로 저장한다.
  /// 2026-11-25 사용 테스트 G11: 이 응답으로 모임이 어떻게 되는지 돌려준다 (모두 응답해 후보 만들기가 시작되는지 등.
  /// 제출 안내 문구용, surveyStep과 같은 기준). 확인하지 못하면 기다리는 중으로 본다.
  Future<SurveyStep> submitAnswer({
    required String sessionId,
    required UserPreferences preferences,
    required String note,
    List<String> slotRanks = const [],
  }) async {
    final user = await _timed(ensureSignedIn());
    final id = GroupMember.docId(sessionId, user.uid);
    final sessionRef = _sessions.doc(sessionId);
    final memberRef = _members.doc(id);

    // 2026-11-24 버그 점검 H11: 시간 제한이 있는 트랜잭션으로 (끊긴 상태에서 끝없이 '제출하는 중'이 되지 않게).
    // 상태 확인과 저장을 한 번에 해서, 후보 만들기가 막 시작된 뒤에 응답이 들어가지 않게 한다.
    final session = await _transaction((transaction) async {
      final doc = await transaction.get(sessionRef);
      if (!doc.exists) throw Exception('방장이 이 모임을 삭제했어요.');
      final session = GroupSession.fromDoc(doc);
      if (session.status != GroupStatus.collecting) {
        throw Exception('이미 코스 만들기가 시작되어 응답을 바꿀 수 없어요.');
      }
      if (!(await transaction.get(memberRef)).exists) {
        throw Exception('모임에 참여한 사람만 응답할 수 있어요.');
      }
      transaction.set(_firestore.collection('group_preferences').doc(id), {
        'sessionId': sessionId,
        'userId': user.uid,
        ...preferences.toMap(),
        'note': note.trim(),
        // 칸 순위 (2026-12-09, 이번 모임에만 쓴다. 비어 있으면 칸마다 같은 무게)
        'slotRanks': GroupSurveyAnswer.slotRanksFrom(slotRanks),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      transaction.update(memberRef, {'isCompleted': true});
      return session;
    });

    try {
      return surveyStep(session, await _loadMembers(sessionId));
    } catch (e) {
      debugPrint('응답 뒤 모임 진행 확인 실패: $e');
      return SurveyStep.waiting;
    }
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
        // 판단은 surveyStep 한 곳에서 (2026-11-25 사용 테스트 G7·G11, 설문 제출 안내도 같은 기준)
        // - 예상 인원만큼 응답했고 들어와 있는 사람이 모두 응답했으면 바로 진행
        //   (방장 혼자 먼저 응답했다고 진행되지 않도록 예상 인원을 기다린다)
        // - 방장이 정한 마감이 지나면 응답한 사람(2명 이상) 기준으로 진행. 1명뿐이면 2명째가 응답하는 순간 진행
        // - 강제 마감(방장 마감과 안전장치 중 늦은 것, surveyForcedEnd): 한 명이라도 응답했으면 그 응답으로 진행하고,
        //   아무도 응답하지 않았으면 모임을 취소한다.
        //   2026-11-24 버그 점검 H6: 강제 마감이 약속 시각을 정한 때보다 앞이면(응답할 시간이 없었음) 취소하지 않고 기다린다.
        switch (surveyStep(session, members)) {
          case SurveyStep.waiting:
            break;
          case SurveyStep.cancel:
            await _cancel(session.id);
          case SurveyStep.everyoneResponded || SurveyStep.deadlinePassed || SurveyStep.forcedEnd:
            await _generateCandidates(session.id, from: GroupStatus.collecting);
        }
      case GroupStatus.generating:
        // 후보를 만들던 앱이 중간에 꺼진 경우(3분 넘게 소식 없음) 다른 앱이 이어서 만든다.
        if (session.isGeneratingStale) {
          await _generateCandidates(session.id, from: GroupStatus.generating);
        }
      case GroupStatus.voting when session.opinionFlow:
        // 2026-12-03 새 규칙: 모두 [좋아요]면 바로, 아니면 마감이 지나면 한 번에 합쳐 확정한다 (opinionAction).
        // 합치던 앱이 꺼졌으면(3분 넘게 확정되지 않음) 다른 앱이 이어받는다.
        if (session.mergingAt != null) {
          if (session.isMergingStale) await _finishOpinions(session.id);
        } else if (opinionAction(session, members) == OpinionAction.finish) {
          await _finishOpinions(session.id);
        }
      case GroupStatus.voting:
        // 단톡방 투표처럼 과반이 되면 확정한다 (2026-11-12 변경, 전에는 방장이 정한 마감에 확정).
        // 과반이 넘은 코스가 있고 남은 사람이 다 투표해도 결과가 안 바뀌면 모두 투표하기 전이라도 바로 확정한다.
        // 모두 투표했는데 과반이 없으면 "과반이 없어요" 알림을 보내고 10분 동안 표가 바뀌기를 기다린 뒤,
        // 그래도 없으면 가장 많이 고른 코스로 정한다 (같으면 아무도 크게 아쉽지 않은 코스). 2026-11-13 변경
        // 판단은 votingAction 한 곳에서 (모임 시나리오 시험도 같은 함수를 쓴다, 2026-11-26)
        switch (votingAction(session, members)) {
          case VotingAction.wait:
            break;
          case VotingAction.finish:
            await _finishVoting(session.id, members);
          case VotingAction.markStalled:
            // 모두 투표했는데 과반이 없다고 한 번만 표시하고, 기다리기 시작한 시각을 남긴다 (알림·화면 안내에 쓴다).
            await _sessions.doc(session.id).update({
              'voteStalledRound': session.round,
              'voteStalledAt': FieldValue.serverTimestamp(),
            });
        }
      case GroupStatus.confirmed:
        // 수정 요청 찬반 시간(10분)이 지났으면 통과한 요청만 반영하고 정리한다.
        final editUntil = session.editRoundUntil;
        if (editUntil != null && Kst.now().isAfter(editUntil)) {
          await _updateEdits(session.id, members.length, await _tastesOf(session.id), (s) => s.editProposals);
        }
      case GroupStatus.cancelled:
        break;
    }
  }

  /// 투표 중인 모임을 지금 어떻게 할지 ([advanceIfReady]와 모임 시나리오 시험이 같은 기준을 쓴다)
  /// - 투표 마감(방장 설정)이 지났거나, 마감을 껐으면 약속 30분 전(voteForcedEnd, G7) → 끝
  /// - 결과가 바뀔 수 없으면([canDecideNow]) → 끝
  /// - 모두 투표했는데 과반이 없으면 "과반이 없어요"를 한 번 남기고([VotingAction.markStalled]),
  ///   [GroupSession.voteStallGrace]가 지나도 그대로면 → 끝
  /// 2026-11-24 버그 점검 M16: '모두'와 과반은 투표 대상(설문을 낸 사람 + 투표한 사람)으로 센다.
  /// 설문을 안 내고 투표도 안 한 사람(투표 중에 들어온 사람 등) 때문에 멈추지 않게.
  static VotingAction votingAction(GroupSession session, List<GroupMember> members, {DateTime? now}) {
    final at = now ?? Kst.now();
    final voters = session.votersAmong(members);
    final tally = tallyVotes(session, members);
    final allVoted = tally.voted >= voters.length;
    final decided = canDecideNow(
      approvals: tally.approvals,
      noneCount: tally.noneCount,
      voted: tally.voted,
      memberCount: voters.length,
      // 2026-11-25 사용 테스트 G8: 주인공이 투표 대상인데 아직 투표하지 않았으면 과반으로 미리 확정하지 않는다
      honoreePending: pendingHonoree(session, voters) != null,
    );
    final stallDecideAt = session.stallDecideAt;
    final stallOver = allVoted && stallDecideAt != null && at.isAfter(stallDecideAt);
    if (at.isAfter(voteForcedEnd(session)) || decided || stallOver) return VotingAction.finish;
    if (allVoted && session.voteStalledRound != session.round) return VotingAction.markStalled;
    return VotingAction.wait;
  }

  /// 지금 바로 투표를 끝낼 수 있는지 (docs/specs/group_recommend.md 투표)
  /// - '다 별로예요'가 과반이면 끝 (새 후보)
  /// - 과반이 넘은 코스가 있고, 남은 사람이 전부 다른 코스를 골라도 그 코스를 따라잡을 수 없으면 끝
  ///   (예: 4명 중 A 3, B 1, 남은 1명 → B는 최대 2라 A 확정 / A 3, B 2, 남은 1명 → B가 동점이 될 수 있어 기다림)
  /// - 모두 투표했고 과반 코스가 있으면 끝 (여러 코스가 과반이면 동점 순서로 정한다)
  /// - 2026-11-25 사용 테스트 G8: [honoreePending](주인공이 투표 대상인데 아직 투표하지 않음)이면 과반 코스가 있어도
  ///   미리 확정하지 않고 주인공을 기다린다. ('다 별로예요' 과반은 주인공 표로 바뀌지 않아서 그대로 새 후보)
  ///   투표 마감·강제 마감·'과반 없음' 10분 대기는 그대로라 주인공이 끝내 투표하지 않아도 멈추지 않는다.
  static bool canDecideNow({
    required Map<String, int> approvals,
    required int noneCount,
    required int voted,
    required int memberCount,
    bool honoreePending = false,
  }) {
    final half = memberCount / 2;
    if (noneCount > half) return true;
    if (approvals.isEmpty || honoreePending) return false;

    final ranked = approvals.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final best = ranked.first.value;
    if (best <= half) return false;
    if (voted >= memberCount) return true;

    final remaining = memberCount - voted;
    final runnerUp = ranked.length > 1 ? ranked[1].value : 0;
    return runnerUp + remaining < best;
  }

  /// 2026-11-25 사용 테스트 G8: 주인공이 투표 대상([voters])인데 이번 라운드에 아직 투표하지 않았으면 그 주인공, 아니면 null
  /// (설문도 안 내고 투표도 안 한 주인공은 투표 대상이 아니라서 기다리지 않는다. GroupSession.votersAmong)
  static GroupMember? pendingHonoree(GroupSession session, List<GroupMember> voters) {
    final id = session.honoreeId;
    if (id == null) return null;
    final honoree = voters.where((m) => m.userId == id).firstOrNull;
    return honoree != null && honoree.votesIn(session.round) == null ? honoree : null;
  }

  /// 대기실 안내용 (G8): 과반으로 정할 수 있는데 주인공의 투표를 기다리는 중이면 그 주인공, 아니면 null
  static GroupMember? honoreeToWaitFor(GroupSession session, List<GroupMember> members) {
    // 의견 받기(2026-12-03 최종 방식)는 과반으로 정하지 않는다
    if (session.status != GroupStatus.voting || session.opinionFlow) return null;
    final voters = session.votersAmong(members);
    final honoree = pendingHonoree(session, voters);
    if (honoree == null) return null;
    final tally = tallyVotes(session, members);
    final noneMajority = tally.noneCount > voters.length / 2;
    final decidable = canDecideNow(
      approvals: tally.approvals,
      noneCount: tally.noneCount,
      voted: tally.voted,
      memberCount: voters.length,
    );
    return decidable && !noneMajority ? honoree : null;
  }

  /// 대기실 '과반이 없어요' 팝업용: 모두(투표 대상) 투표했는데 과반이 없어서 표가 바뀌기를 기다리는 중인지.
  /// [advanceIfReady]가 voteStalledRound를 남기는 조건과 같지만, 그 표시를 기다리지 않고 표만 보고 바로 판단한다.
  /// 기다리는 시간([GroupSession.stallDecideAt])이나 투표 마감이 지났으면 곧 정해지니 기다리는 중이 아니다.
  static bool isWaitingForMajority(GroupSession session, List<GroupMember> members, {DateTime? now}) {
    if (session.status != GroupStatus.voting || session.opinionFlow) return false;
    final voters = session.votersAmong(members);
    final tally = tallyVotes(session, members);
    if (tally.voted == 0 || tally.voted < voters.length) return false;
    final decided = canDecideNow(
      approvals: tally.approvals,
      noneCount: tally.noneCount,
      voted: tally.voted,
      memberCount: voters.length,
    );
    if (decided) return false;
    final at = now ?? Kst.now();
    final decideAt = session.stallDecideAt;
    if (decideAt != null && at.isAfter(decideAt)) return false;
    return !at.isAfter(voteForcedEnd(session));
  }

  /// 이번 라운드 투표 집계 (투표한 사람 수, 코스별 '괜찮아요' 수, '다 별로예요' 수)
  static ({int voted, Map<String, int> approvals, int noneCount}) tallyVotes(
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
    return (voted: voted, approvals: approvals, noneCount: noneCount);
  }

  /// 투표 시간 기본값: 투표를 시작할 때([from])부터 약속까지의 대략 절반 (최소 30분, 최대 24시간).
  /// 2026-11-25 사용 테스트 G7: 투표 마감이 응답 마감과 약속 사이의 대략 중간이 되게. 최대 하루로 둔 건, 일주일 뒤 약속에
  /// 사흘 넘게 투표를 열어 두면 투표를 안 한 사람 때문에 오래 기다려서다. (전에는 남은 시간에 따라 24시간~30분 고정)
  static Duration voteWindowFor(DateTime from, DateTime meetingStart) {
    final half = meetingStart.difference(from) ~/ 2;
    if (half < minVoteWindow) return minVoteWindow;
    if (half > maxVoteWindow) return maxVoteWindow;
    return half;
  }

  /// [from]에 투표를 시작하면 기본 마감: [voteWindowFor] 뒤를 10분 단위로 올리고 밤이면 아침 9시로, 약속 10분 전까지 (G7)
  /// [since]: 지금 약속을 정하는 때. 약속까지 40분이 안 남았으면 40분 남은 약속처럼 잰다 (deadlineAnchorFor)
  static DateTime defaultVoteDeadline(DateTime from, DateTime meetingStart, {DateTime? since}) {
    meetingStart = deadlineAnchorFor(meetingStart, since: since);
    return _niceTime(from.add(voteWindowFor(from, meetingStart)), voteLatest(meetingStart));
  }

  /// 후보가 나왔을 때의 투표 마감.
  /// - 방장이 마감을 껐으면 null (과반이 날 때까지 열어 두고, 약속 30분 전에 정한다)
  /// - 방장이 정한 마감이 아직 10분 넘게 남았으면 그대로 (약속 10분 전까지, G7)
  /// - 이미 지났거나 10분도 안 남았으면(후보가 늦게 나옴, '다 별로예요'로 새 후보) 지금부터 기본값으로 다시
  DateTime? _voteDeadlineFor(GroupSession session) {
    // 번개 모임은 마감 없이 방장이 마친다 (2026-12-09)
    if (!session.voteDeadlineEnabled || session.isFlash) return null;
    final now = Kst.now();
    final host = session.voteDeadline;
    final latest = voteLatest(session.deadlineAnchor);
    if (host != null && host.isAfter(now.add(const Duration(minutes: 10)))) {
      return host.isAfter(latest) ? latest : host;
    }
    return defaultVoteDeadline(now, session.deadlineAnchor);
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
    final user = await _timed(ensureSignedIn());
    final sessionRef = _sessions.doc(sessionId);
    final memberRef = _members.doc(GroupMember.docId(sessionId, user.uid));
    // 2026-11-24 버그 점검 H11: 시간 제한이 있는 트랜잭션으로. 그사이 투표가 끝났거나 새 후보가 나왔으면 알린다.
    await _transaction((transaction) async {
      final session = GroupSession.fromDoc(await transaction.get(sessionRef));
      if (session.status != GroupStatus.voting || session.round != round) {
        throw Exception('투표가 이미 끝났거나 새 후보가 나왔어요. 화면을 다시 확인해 주세요.');
      }
      // 2026-11-26: 마지막 후보 묶음에서는 '다 별로예요'(새 후보 받기)를 받지 않는다 (GroupSession.maxVoteRounds)
      if (session.isLastVoteRound && choices.contains(voteNone)) {
        throw Exception('마지막 후보라 새 후보를 더 받을 수 없어요. 괜찮은 코스를 골라 주세요.');
      }
      if (!(await transaction.get(memberRef)).exists) {
        throw Exception('모임에 참여한 사람만 투표할 수 있어요.');
      }
      transaction.update(memberRef, {
        'votes': choices,
        'voteRound': round,
      });
    });
  }

  /// 방장: 투표 마감을 기다리지 않고 지금까지의 표로 코스를 정한다. 다시 추천하지 않는다.
  /// 2026-11-26 모임 시나리오 시험: 투표하지 않는 사람이 하나라도 있으면 '과반 없음 10분'이 시작되지 않아
  /// 10번 중 2~3번은 투표 마감(최대 하루)까지 기다려서야 정해졌다.
  /// 2026-12-09 번개 모임 방장: 다 모이지 않아도 지금까지 응답한 사람 기준으로 코스를 만든다 (한 명 이상 응답했을 때)
  Future<void> finishSurveyNow(String sessionId) async {
    final user = await _timed(ensureSignedIn());
    final session = await loadSession(sessionId);
    if (session == null || session.status != GroupStatus.collecting) {
      throw Exception('지금은 응답을 받는 중이 아니에요. 화면을 다시 확인해 주세요.');
    }
    if (!session.isHost(user.uid)) throw Exception('방장만 응답 받기를 마칠 수 있어요.');
    final members = await _loadMembers(sessionId);
    if (!members.any((m) => m.isCompleted)) throw Exception('아직 아무도 응답하지 않았어요. 한 명 이상 응답하면 마칠 수 있어요.');
    await _generateCandidates(sessionId, from: GroupStatus.collecting);
  }

  Future<void> finishVotingNow(String sessionId) async {
    final user = await _timed(ensureSignedIn());
    final session = await loadSession(sessionId);
    if (session == null || session.status != GroupStatus.voting) {
      throw Exception('지금은 투표 중이 아니에요. 화면을 다시 확인해 주세요.');
    }
    if (!session.isHost(user.uid)) throw Exception('방장만 투표를 마칠 수 있어요.');
    await _finishVoting(sessionId, await _loadMembers(sessionId), byHost: true);
  }

  Future<List<GroupSurveyAnswer>> _loadAnswers(String sessionId) async {
    final snapshot = await _timed(_firestore
        .collection('group_preferences')
        .where('sessionId', isEqualTo: sessionId)
        .get());

    return snapshot.docs.map((doc) {
      final data = doc.data();
      return GroupSurveyAnswer(
        userId: data['userId']?.toString() ?? '',
        preferences: UserPreferences.fromMap(data),
        note: data['note']?.toString() ?? '',
        slotRanks: GroupSurveyAnswer.slotRanksFrom(data['slotRanks']),
      );
    }).toList();
  }

  /// 후보를 만드는 앱이 '아직 만드는 중'을 남기는 간격 (2026-11-24 버그 점검 M20)
  static const generatingBeatEvery = Duration(seconds: 30);

  /// 상태를 [from] → generating 으로 잠근 앱만 후보를 만든다.
  /// 2026-11-24 버그 점검 M20·M21 (후보 만들기가 2분을 넘으면 다른 앱이 이어받으며 결과를 버리던 문제)
  /// - 만드는 앱은 30초마다 generatingBeat를 남긴다. 3분 넘게 소식이 없을 때만 다른 앱이 이어받는다.
  /// - 같은 후보 만들기(generatingRun)에서 먼저 끝낸 앱의 결과를 쓴다. 이어받은 뒤 원래 앱이 먼저 끝나도 버리지 않는다.
  ///   (한 번 쓰면 투표 중이 되어 나머지는 버린다. 같은 라운드의 후보가 두 번 바뀌지 않는다)
  /// - 실패하면 지금 맡은 앱(generatingBy)만 원래 상태(generatingFrom: 설문 중 / 투표 중)로 돌린다.
  Future<void> _generateCandidates(
    String sessionId, {
    required GroupStatus from,
    List<String> excludePlaceIds = const [],
  }) async {
    final ref = _sessions.doc(sessionId);
    final me = _newToken();

    final lock = await _transaction<({String run, GroupStatus restore})?>((transaction) async {
      final doc = await transaction.get(ref);
      final data = doc.data();
      if (data == null) return null;
      final current = GroupSession.fromDoc(doc);
      if (current.status != from) return null;

      var run = _newToken();
      var restore = from;
      if (from == GroupStatus.generating) {
        // 맡은 앱이 3분 넘게 소식이 없을 때만 이어받는다. 같은 후보 만들기라 run은 그대로 둔다.
        if (!current.isGeneratingStale) return null;
        run = data['generatingRun']?.toString() ?? run;
        restore = _statusNamed(data['generatingFrom']) ??
            (current.candidates.isEmpty ? GroupStatus.collecting : GroupStatus.voting);
      }

      transaction.update(ref, {
        'status': GroupStatus.generating.name,
        // 2026-12-10 웹 사용 테스트 '만드는 중 화면이 두 번씩 나와요': 이어받거나 실패 직후 다시 만들 때는 처음 시작 시각을
        // 그대로 둔다. 새로 찍으면 모두의 화면이 0%부터 다시 시작해 두 번 만드는 것처럼 보였다.
        'generatingAt': current.keepsGeneratingStart ? data['generatingAt'] : FieldValue.serverTimestamp(),
        'generatingBeat': FieldValue.serverTimestamp(),
        'generatingBy': me,
        'generatingRun': run,
        'generatingFrom': restore.name,
        if (excludePlaceIds.isNotEmpty)
          'excludedPlaceIds': FieldValue.arrayUnion(excludePlaceIds),
      });
      return (run: run, restore: restore);
    });

    if (lock == null) return;

    final snapshot = await _timed(ref.get());
    final session = GroupSession.fromDoc(snapshot);
    final startedAt = DateTime.now();
    final beat = Timer.periodic(generatingBeatEvery, (_) => _beat(ref, lock.run));

    try {
      final memberDocs =
          await _members.where('sessionId', isEqualTo: sessionId).get();
      final nicknames = {
        for (final doc in memberDocs.docs)
          GroupMember.fromMap(doc.data()).userId:
              GroupMember.fromMap(doc.data()).nickname,
      };
      final answers = await _loadAnswers(sessionId);
      final voteDeadline = _voteDeadlineFor(session);
      final bool written;

      // 2026-12-03 최종 방식: 설문을 마친 모임은 처음부터 코스 1개를 짜고 의견을 받는다.
      // (예전 방식으로 투표 중이던 모임의 '다 별로예요' 새 후보는 예전대로 3개)
      // 계산 재료(취향 포함)를 둘 참여자 전용 문서의 규칙이 아직 없으면(firestore.rules 배포 전) 예전 방식으로 짠다.
      if (lock.restore == GroupStatus.collecting && await _opinionFlowReady(sessionId)) {
        final draft = await GroupRecommendService().buildDraft(
          session: session,
          answers: answers,
          nicknames: nicknames,
          // 같은 사람들끼리의 지난 모임에서 아쉬웠던 사람을 먼저 챙긴다 (2026-12-08). 장소를 찾는 동안 같이 읽는다
          pastCourses: _pastConfirmedSatisfactions(sessionId),
        );
        written = await _writeIfSameRun(
          ref,
          lock.run,
          {
            'status': GroupStatus.voting.name,
            'candidates': [draft.candidate.toMap()],
            // 2026-12-08: 카페 종류는 모두의 답을 합친 것. 남겨 두면 의견 받기·코스 고치기·확정 뒤 일정도 같은 종류로 찾는다
            'cafeKind': GroupRecommendService.cafeKindFor(session, answers),
            'round': session.round + 1,
            'voteDeadline': voteDeadline == null ? null : Kst.timestamp(voteDeadline),
            'opinionFlow': true,
            'opinionResults': const <Map<String, dynamic>>[],
            'mergingAt': null,
          },
          also: (transaction) => transaction.set(_consensusDoc(sessionId), draft.state.toMap()),
        );
      } else {
        final candidates = await GroupRecommendService().buildCandidates(
          session: session,
          answers: answers,
          nicknames: nicknames,
        );
        written = await _writeIfSameRun(ref, lock.run, {
          'status': GroupStatus.voting.name,
          'candidates': candidates.map((c) => c.toMap()).toList(),
          'cafeKind': GroupRecommendService.cafeKindFor(session, answers),
          'round': session.round + 1,
          'voteDeadline': voteDeadline == null ? null : Kst.timestamp(voteDeadline),
          'opinionFlow': false,
        });
      }
      // 칸마다 AI를 부르게 바뀐 뒤(2026-11-24) 실제로 얼마나 걸리는지 Android Studio 실행 창에서 보려고 남긴다.
      debugPrint('모임 후보 만들기 ${DateTime.now().difference(startedAt).inSeconds}초'
          '${written ? '' : ' (그사이 다른 앱이 먼저 끝내서 이 결과는 쓰지 않음)'}');
    } catch (e) {
      // 실패하면 원래 상태(투표 중이었으면 투표 중)로 돌려서 다시 시도할 수 있게 한다.
      // 다른 앱이 이어받아 만드는 중이면 건드리지 않는다. (라운드는 그대로라 '후보가 나왔어요' 푸시가 가지 않는다)
      try {
        await _restoreIfMine(ref, me, lock.restore);
      } catch (restoreError) {
        debugPrint('후보 만들기 실패 후 상태 되돌리기 실패: $restoreError');
      }
      rethrow;
    } finally {
      beat.cancel();
    }
  }

  /// 'collecting' 같은 이름 → 상태 (모르면 null)
  static GroupStatus? _statusNamed(Object? name) =>
      GroupStatus.values.where((s) => s.name == name).firstOrNull;

  /// 이 앱 실행을 구분하는 임의의 글자 (후보 만들기 잠금)
  static String _newToken() {
    final random = Random();
    return '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
        '${random.nextInt(0x3fffffff).toRadixString(36)}';
  }

  /// 아직 같은 후보 만들기 중이면 '만드는 중' 시각을 남긴다 (실패해도 다음에 다시)
  Future<void> _beat(DocumentReference<Map<String, dynamic>> ref, String run) async {
    try {
      await _transaction((transaction) async {
        final data = (await transaction.get(ref)).data();
        if (data == null || data['status'] != GroupStatus.generating.name || data['generatingRun'] != run) return;
        transaction.update(ref, {'generatingBeat': FieldValue.serverTimestamp()});
      });
    } catch (e) {
      debugPrint('후보 만들기 진행 알리기 실패: $e');
    }
  }

  /// 같은 후보 만들기([run])가 아직 진행 중일 때만 결과를 쓴다. 다른 앱이 먼저 써서 투표 중이 됐으면 버린다.
  /// (run이 없는 예전 잠금이면 상태만 본다)
  /// [also]: 같은 트랜잭션에서 함께 쓸 것 (의견 받기의 계산 재료 문서)
  Future<bool> _writeIfSameRun(
    DocumentReference<Map<String, dynamic>> ref,
    String run,
    Map<String, dynamic> fields, {
    void Function(Transaction transaction)? also,
  }) {
    return _transaction<bool>((transaction) async {
      final data = (await transaction.get(ref)).data();
      if (data == null || data['status'] != GroupStatus.generating.name) return false;
      final current = data['generatingRun'];
      if (current != null && current != run) return false;
      transaction.update(ref, fields);
      also?.call(transaction);
      return true;
    });
  }

  // ── 의견 받기 (2026-12-03 최종 방식, reports/모임 코스 짜기 최종 방식 2026-12-03.md · 같은 날 새 규칙) ──
  // 처음 코스 1개가 나오면 각자 [좋아요] 또는 [한 칸 바꾸기] 의견을 하나 낸다 (마감 전까지 바꿀 수 있다, 안 내도 된다).
  // 모두 [좋아요]면 바로, 바꾸자는 의견이 있으면 마감(투표 마감과 같은 규칙)에 한 앱이 합치기를 맡아(mergingAt)
  // 바꾸기 조합을 모두의 만족도로 견줘 한 번에 합치고 확정한다 (GroupConsensus.merge).
  // 계산 재료(칸마다 후보·사람마다 취향·이동 규칙)는 참여자만 읽는 문서(group_sessions/{id}/private/consensus)에 둔다.

  DocumentReference<Map<String, dynamic>> _consensusDoc(String sessionId) =>
      _sessions.doc(sessionId).collection('private').doc('consensus');

  /// 참여자 전용 문서를 쓸 수 있는지 (firestore.rules에 private 규칙이 배포됐는지). 한 번 되면 앱이 켜져 있는 동안 기억한다.
  static bool _privateDocReady = false;

  Future<bool> _opinionFlowReady(String sessionId) async {
    if (_privateDocReady) return true;
    try {
      await _timed(_consensusDoc(sessionId).get());
      return _privateDocReady = true;
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      debugPrint('의견 받기 문서 규칙이 아직 없어 예전 방식(후보 3개 투표)으로 짭니다. firestore.rules를 배포해 주세요.');
      return false;
    }
  }

  /// 의견 받기의 계산 재료 (없거나 모양이 맞지 않으면 null)
  Future<GroupConsensusState?> loadConsensus(String sessionId) async {
    final doc = await _timed(_consensusDoc(sessionId).get());
    return GroupConsensusState.fromMap(doc.data());
  }

  /// 내 의견 내기 (한 사람에 하나, 마감 전까지 바꿀 수 있다). [opinion]의 round는 지금 코스의 round여야 한다.
  /// 합치기를 시작했으면(마감) 받지 않는다. 합치기 시작과 동시에 내면 둘 중 하나만 된다 (모임 문서를 함께 읽는 트랜잭션).
  Future<void> submitOpinion({required String sessionId, required GroupOpinion opinion}) async {
    final user = await _timed(ensureSignedIn());
    await _writeOpinion(sessionId, user.uid, opinion.round, opinion.toMap());
  }

  /// 내 의견 거두기 (아무 의견도 안 낸 상태로)
  Future<void> withdrawOpinion({required String sessionId, required int round}) async {
    final user = await _timed(ensureSignedIn());
    await _writeOpinion(sessionId, user.uid, round, null);
  }

  /// 내 요청 저장 ('AI에게 수정 요청하기', 2026-12-07). 이번 코스의 요청을 통째로 바꾼다: 같은 칸은 하나, 최대 3개, 순위는 1부터.
  /// 요청을 내면 [이대로 좋아요]가 풀린다. 빈 목록이면 요청을 모두 지운다. 마감(합치기 시작) 뒤에는 받지 않는다.
  Future<void> saveRequests({required String sessionId, required int round, required List<GroupRequest> requests}) async {
    final user = await _timed(ensureSignedIn());
    final list = GroupRequest.normalized([for (final r in requests) if (r.round == round) r]);
    final sessionRef = _sessions.doc(sessionId);
    final memberRef = _members.doc(GroupMember.docId(sessionId, user.uid));
    await _transaction((transaction) async {
      final session = GroupSession.fromDoc(await transaction.get(sessionRef));
      if (!session.collectingOpinions || session.round != round) {
        throw Exception('의견 받기가 이미 끝났어요. 화면을 다시 확인해 주세요.');
      }
      if (!(await transaction.get(memberRef)).exists) {
        throw Exception('모임에 참여한 사람만 요청할 수 있어요.');
      }
      transaction.update(memberRef, {
        'requests': [for (final r in list) r.toMap()],
        'opinion': FieldValue.delete(),
      });
    });
  }

  Future<void> _writeOpinion(String sessionId, String uid, int round, Map<String, dynamic>? value) async {
    final sessionRef = _sessions.doc(sessionId);
    final memberRef = _members.doc(GroupMember.docId(sessionId, uid));
    await _transaction((transaction) async {
      final session = GroupSession.fromDoc(await transaction.get(sessionRef));
      if (!session.collectingOpinions || session.round != round) {
        throw Exception('의견 받기가 이미 끝났어요. 화면을 다시 확인해 주세요.');
      }
      if (!(await transaction.get(memberRef)).exists) {
        throw Exception('모임에 참여한 사람만 의견을 낼 수 있어요.');
      }
      // [이대로 좋아요]를 누르면 내 요청을 지운다 (요청을 내면 좋아요가 풀린다: [saveRequests])
      transaction.update(memberRef, {
        'opinion': value ?? FieldValue.delete(),
        if (value != null && value['kind'] == GroupOpinion.like) 'requests': FieldValue.delete(),
      });
    });
  }

  /// 의견을 받는 모임을 지금 어떻게 할지 ([advanceIfReady]와 시험이 같은 기준을 쓴다, 2026-12-03 새 규칙 ⑧)
  /// - 마감(방장이 정한 마감, 껐으면 약속 30분 전)이 지났으면 끝. 의견을 안 낸 사람이 있어도 정한다.
  /// - 의견을 기다리는 사람(설문을 낸 사람 + 의견을 낸 사람)이 모두 [좋아요]를 눌렀으면 바로 끝 (바꿀 것이 없다)
  /// - 바꾸자는 의견이 하나라도 있으면 마감까지 기다렸다가 한 번에 합친다 (의견마다 합치지 않는다).
  ///   방장은 그 전에 [finishOpinionsNow]로 마칠 수 있다.
  static OpinionAction opinionAction(GroupSession session, List<GroupMember> members, {DateTime? now}) {
    if (!session.collectingOpinions) return OpinionAction.wait;
    final at = now ?? Kst.now();
    if (at.isAfter(voteForcedEnd(session))) return OpinionAction.finish;
    final allAgreed = session.opinionVotersAmong(members).every((m) => m.likedIn(session.round));
    return allAgreed ? OpinionAction.finish : OpinionAction.wait;
  }

  /// 마감까지 남은 시간 한 줄 (예: "2일 3시간 남았어요", "3시간 20분 남았어요", "곧 마감돼요")
  static String timeLeftText(DateTime deadline, {DateTime? now}) {
    final left = deadline.difference(now ?? Kst.now());
    if (left.inMinutes < 1) return '곧 마감돼요';
    final days = left.inDays;
    final hours = left.inHours % 24;
    final minutes = left.inMinutes % 60;
    if (days > 0) return '$days일${hours > 0 ? ' $hours시간' : ''} 남았어요';
    if (left.inHours > 0) return '${left.inHours}시간${minutes > 0 ? ' $minutes분' : ''} 남았어요';
    return '$minutes분 남았어요';
  }

  /// 방장: 마감을 기다리지 않고 지금까지 낸 의견으로 합쳐 확정한다.
  Future<void> finishOpinionsNow(String sessionId) async {
    final user = await _timed(ensureSignedIn());
    final session = await loadSession(sessionId);
    if (session == null || !session.collectingOpinions) {
      throw Exception('지금은 의견을 받는 중이 아니에요. 화면을 다시 확인해 주세요.');
    }
    if (!session.isHost(user.uid)) throw Exception('방장만 의견 받기를 마칠 수 있어요.');
    await _finishOpinions(sessionId, byHost: true);
  }

  /// 의견을 한 번에 합쳐 확정한다 (최종 방식 ⑥).
  /// 1. 합치기를 맡는다 (mergingAt. 이때부터 의견을 받지 않는다. 맡은 앱이 3분 넘게 확정하지 못하면 다른 앱이 이어받는다)
  /// 2. 이번 코스에 낸 의견을 모아 [GroupRecommendService.mergeOpinions]로 합치고 실제 길로 확인한다
  /// 3. 합친 코스로 확정하고, 의견마다 결과를 남긴다 (각자에게 자기 결과를 보여 준다)
  /// 계산 재료가 없으면(읽지 못함) 처음 코스 그대로 확정한다.
  Future<void> _finishOpinions(String sessionId, {bool byHost = false}) async {
    final ref = _sessions.doc(sessionId);
    final claimed = await _transaction<GroupSession?>((transaction) async {
      final session = GroupSession.fromDoc(await transaction.get(ref));
      if (session.status != GroupStatus.voting || !session.opinionFlow || session.candidates.isEmpty) return null;
      if (session.mergingAt != null && !session.isMergingStale) return null;
      transaction.update(ref, {'mergingAt': FieldValue.serverTimestamp()});
      return session;
    });
    if (claimed == null) return;

    final members = await _loadMembers(sessionId);
    final draft = claimed.candidates.first;
    var winner = draft;
    var results = const <GroupOpinionResult>[];
    var mergeFailed = false;
    final opinions = [
      for (final m in members)
        if (m.likedIn(claimed.round))
          if (m.opinionIn(claimed.round) case final opinion?) opinion,
    ];
    final requests = {
      for (final m in members)
        if (m.requestsIn(claimed.round) case final list when list.isNotEmpty) m.userId: list,
    };
    try {
      final state = await loadConsensus(sessionId);
      if (state != null && state.round == claimed.round && requests.isNotEmpty) {
        final merged = await GroupRecommendService().mergeOpinions(
          session: claimed,
          draft: draft,
          state: state,
          requests: requests,
          answers: await _loadAnswers(sessionId),
          nicknames: {for (final m in members) m.userId: m.nickname},
        );
        // 합친 코스에 장소가 하나도 없으면 처음 코스로 정한다 (2026-12-09: 빈 코스가 모두의 일정에 저장되지 않게)
        if (merged.candidate.stops.isNotEmpty) {
          winner = merged.candidate;
          results = merged.results;
        } else {
          debugPrint('의견 합치기: 합친 코스에 장소가 없어 처음 코스 그대로 확정');
        }
      } else if (state == null) {
        debugPrint('의견 합치기: 계산 재료가 없어 처음 코스 그대로 확정');
      }
    } catch (e) {
      // 합치다 실패하면 처음 코스로 정한다 (같은 실패가 되풀이돼 약속이 다가오는데 확정이 멈추지 않게).
      // 연결이 끊긴 거면 아래 확정도 실패해서 맡은 표시(mergingAt)가 남고, 3분 뒤 다른 앱이 처음부터 다시 합친다.
      debugPrint('의견 합치기 실패, 처음 코스로 정함: $e');
      mergeFailed = true;
      winner = draft;
      results = const [];
    }
    await _confirm(
      claimed,
      winner,
      members,
      reason: mergeFailed
          ? mergeFailedReason(byHost: byHost)
          : opinionConfirmReason(opinions, results, byHost: byHost, requestCount: requests.values.fold(0, (t, l) => t + l.length)),
      extraFields: {
        'candidates': [winner.toMap()],
        'opinionResults': [for (final r in results) r.toMap()],
      },
    );
  }

  /// 합치다 실패해서(검색·AI·연결 문제) 처음 코스로 정했을 때의 이유 한 줄. 실패해도 확정은 멈추지 않는다.
  static String mergeFailedReason({bool byHost = false}) =>
      '${byHost ? '방장이 의견 받기를 마쳤어요. ' : ''}의견을 합치지 못해서 처음 코스로 정했어요';

  /// 의견을 합쳐 확정한 이유 (대기실·일정에 한 줄로 보인다). 누가 무엇을 냈는지는 밝히지 않는다.
  static String opinionConfirmReason(
    List<GroupOpinion> opinions,
    List<GroupOpinionResult> results, {
    bool byHost = false,
    int requestCount = 0,
  }) {
    final start = byHost ? '방장이 의견 받기를 마쳤어요. ' : '';
    // 2026-12-07 요청 방식: 요청 수로만 알린다 (누가 냈는지는 밝히지 않는다)
    final requestResults = [for (final r in results) if (r.isRequest) r];
    if (requestResults.isNotEmpty || requestCount > 0) {
      final total = requestResults.isNotEmpty ? requestResults.length : requestCount;
      final applied = requestResults.where((r) => r.isApplied).length;
      if (applied > 0) return '$start요청 $total개 중 $applied개를 반영했어요';
      return '$start요청 $total개를 모두의 만족도와 거리·조건으로 견줘 보니 처음 코스가 가장 나아서 그대로 정했어요';
    }
    final applied = {for (final r in results) if (r.isApplied) r.slot};
    if (applied.isNotEmpty) return '$start친구 의견으로 ${applied.join('·')} 칸을 바꿔서 정했어요';
    if (opinions.any((o) => o.isChange)) {
      // 반영되지 않은 이유가 하나뿐이면 그 이유를, 여럿이면 모두 견줬다고
      final outcomes = {
        for (final r in results) r.outcome == GroupOpinionResult.harm ? GroupOpinionResult.notBetter : r.outcome,
      };
      final why = switch (outcomes.length == 1 ? outcomes.single : '') {
        GroupOpinionResult.notBetter => '바꾸자는 의견과 모두의 만족도를 견줘 보니 처음 코스가 더 나아서',
        GroupOpinionResult.travel => '바꾸자는 곳이 앞뒤 장소와 너무 멀어져서',
        GroupOpinionResult.blocked => '바꾸자는 곳이 모두가 지키기로 한 조건(못 먹는 음식·예산 등)에 걸려서',
        GroupOpinionResult.unchanged => '바꿀 것이 없어서',
        _ => '바꾸자는 의견을 모두의 만족도와 거리·조건으로 견줘 보니 처음 코스가 가장 나아서',
      };
      return '$start$why, 처음 코스로 정했어요';
    }
    if (opinions.isNotEmpty && opinions.every((o) => o.isLike)) return '$start모두 좋다고 해서 처음 코스로 정했어요';
    return '$start바꾸자는 의견이 없어서 처음 코스로 정했어요';
  }

  /// 이 앱([me])이 아직 후보 만들기를 맡고 있을 때만 [restore] 상태로 되돌린다.
  Future<void> _restoreIfMine(
    DocumentReference<Map<String, dynamic>> ref,
    String me,
    GroupStatus restore,
  ) {
    return _transaction((transaction) async {
      final data = (await transaction.get(ref)).data();
      if (data == null || data['status'] != GroupStatus.generating.name) return;
      if (data['generatingBy'] != null && data['generatingBy'] != me) return;
      transaction.update(ref, {
        'status': restore.name,
        // 응답 받는 중으로 돌아가면 곧 다시 만든다: 그동안 만드는 중 화면을 이어서 보여 준다 (GroupSession.retryingGenerate)
        if (restore == GroupStatus.collecting) 'generateFailedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// 투표를 끝낼 때 후보 순서 (앞이 확정)와 1·2등을 가른 기준.
  /// 1. '괜찮아요' 수  2. 주인공이 고른 코스  3. 최저 만족도(아무도 크게 아쉽지 않게)  4. 알고리즘 점수  5. 추천 순서(A→C)
  /// 2026-11-25 사용 테스트 G8: 가장 많이 고른 코스가 여러 개로 같으면 주인공이 고른 코스를 먼저 (생일 모임에서 주인공이
  /// 가장 덜 좋아하는 코스가 같은 표로 정해지지 않게. 2026-11-13에 뺐던 주인공 동점 규칙을 2번으로 되살림)
  /// [tieBreak]: '괜찮아요' 수가 같아 2번 이하로 갈렸으면 그 기준 (예: '주인공이 고른'), 아니면 null
  static ({
    List<GroupCandidate> ranked,
    Map<String, int> approvals,
    int noneCount,
    String? tieBreak,
  }) rankForConfirm(GroupSession session, List<GroupMember> members) {
    final tally = tallyVotes(session, members);
    final approvals = tally.approvals;
    final honoreeId = session.honoreeId;
    final honoreeVotes = honoreeId == null
        ? null
        : members.where((m) => m.userId == honoreeId).firstOrNull?.votesIn(session.round);

    double minSatisfaction(GroupCandidate c) => c.satisfaction.values.isEmpty
        ? 0
        : c.satisfaction.values.reduce((a, b) => a < b ? a : b);

    // 기준별 비교값 (클수록 우선). 마지막은 추천 순서(앞일수록 우선).
    final criteria = <num Function(GroupCandidate)>[
      (c) => approvals[c.id] ?? 0,
      (c) => honoreeVotes != null && honoreeVotes.contains(c.id) ? 1 : 0,
      minSatisfaction,
      (c) => c.score,
      (c) => -session.candidates.indexOf(c),
    ];
    const labels = [
      null,
      '주인공이 고른',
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

    String? tieBreak;
    if (ranked.length > 1) {
      for (var i = 0; i < criteria.length; i++) {
        if (criteria[i](ranked[0]) != criteria[i](ranked[1])) {
          tieBreak = labels[i];
          break;
        }
      }
    }
    return (ranked: ranked, approvals: approvals, noneCount: tally.noneCount, tieBreak: tieBreak);
  }

  /// 투표 결과 처리 ('괜찮아요' 승인 투표)
  /// - '다 별로예요'가 가장 많이 선택된 후보보다 많으면 새 후보
  /// - 아니면 [rankForConfirm] 순서로 하나를 정한다 ('괜찮아요' 수 → 주인공이 고른 코스(G8) → 최저 만족도 → 점수 → 추천 순서)
  Future<void> _finishVoting(String sessionId, List<GroupMember> members, {bool byHost = false}) async {
    final ref = _sessions.doc(sessionId);
    final session = GroupSession.fromDoc(await ref.get());
    if (session.status != GroupStatus.voting || session.candidates.isEmpty) {
      return;
    }

    final outcome = votingResult(session, members, byHost: byHost);
    final best = outcome.best;
    if (outcome.regenerate) {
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
    await _confirm(session, best, members, reason: outcome.reason);
  }

  /// 투표를 끝낼 때 무엇을 할지 ([_finishVoting]과 모임 시나리오 시험이 같은 기준을 쓴다)
  /// - [regenerate]: '다 별로예요'가 가장 많이 고른 코스보다 많아서 새 후보를 만든다
  /// - 아니면 [best]로 확정하고, 같은 표로 갈렸거나 과반이 없었으면 [reason]을 남긴다
  /// - [byHost]: 방장이 '투표 지금 마치기'를 눌렀다 (다시 추천하지 않고 지금 표로 정한다)
  static ({GroupCandidate best, bool regenerate, String? reason}) votingResult(
    GroupSession session,
    List<GroupMember> members, {
    DateTime? now,
    bool byHost = false,
  }) {
    final result = rankForConfirm(session, members);
    final approvals = result.approvals;
    final noneCount = result.noneCount;
    final best = result.ranked.first;
    final noVotes = approvals.isEmpty && noneCount == 0;
    // 저절로 끝난 때의 이름 (G7: 방장 투표 마감이 있으면 그 마감, 껐으면 약속 30분 전)
    final endName = session.voteDeadlineEnabled && session.voteDeadline != null ? '투표 마감' : '약속 30분 전';

    // 약속 30분 전이 지났으면 다시 추천하지 않고 지금 후보 중에서 정한다 (새 후보를 만들어 투표할 시간이 없다).
    // G7: 방장 투표 마감이 약속 30분 전보다 늦을 수 있어서, 같은 표로 갈렸으면 무엇으로 갈렸는지도 알린다.
    // 2026-12-09 번개 모임은 시각으로 끝나지 않아서 이 규칙을 쓰지 않는다 (방장이 마치면 아래 byHost로 정한다).
    // 30~40분 남았을 때 정한 모임은 '정한 때 + 10분'이 그 시각 (deadlineAnchor)
    if (!session.isFlash && (now ?? Kst.now()).isAfter(voteCutoffFor(session.deadlineAnchor))) {
      String? reason;
      if (noVotes) {
        reason = '$endName까지 투표가 없어서, 모두의 취향에 가장 잘 맞는 ${best.id} 코스로 정했어요';
      } else if (noneCount > (approvals[best.id] ?? 0)) {
        reason = '약속이 30분도 안 남아서 다시 추천하지 않고, 지금 후보 중 ${best.id} 코스로 정했어요';
      } else if (result.tieBreak case final label?) {
        reason = '같은 표라서, $label ${best.id} 코스로 정했어요';
      }
      return (best: best, regenerate: false, reason: reason);
    }

    // 방장이 투표를 마쳤다 (2026-11-26): 다시 추천하지 않고 지금까지의 표로 정한다
    if (byHost) {
      String reason;
      if (noVotes) {
        reason = '방장이 투표를 마쳤는데 표가 없어서, 모두의 취향에 가장 잘 맞는 ${best.id} 코스로 정했어요';
      } else if (result.tieBreak case final label?) {
        reason = '방장이 투표를 마쳤고 같은 표라서, $label ${best.id} 코스로 정했어요';
      } else {
        reason = '방장이 투표를 마쳐서, 가장 많이 고른 ${best.id} 코스로 정했어요';
      }
      return (best: best, regenerate: false, reason: reason);
    }

    if (noneCount > (approvals[best.id] ?? 0)) {
      // 2026-11-26 모임 시나리오 시험: 새 후보는 두 번까지 ([GroupSession.maxVoteRounds]).
      // 마지막 묶음이면 다시 추천하지 않고 지금 후보 중에서 정한다 (끝없이 '다 별로예요' → 새 후보가 되풀이되지 않게).
      if (session.isLastVoteRound) {
        const times = GroupSession.maxVoteRounds - 1;
        return (
          best: best,
          regenerate: false,
          reason: approvals.isEmpty
              ? '새 후보는 $times번까지라, 지금 후보 중 아무도 크게 아쉽지 않은 ${best.id} 코스로 정했어요'
              : '새 후보는 $times번까지라, 지금 후보 중 가장 많이 고른 ${best.id} 코스로 정했어요',
        );
      }
      return (best: best, regenerate: true, reason: null);
    }

    // 1등과 2등이 '괜찮아요' 수가 같았다면, 어떤 기준으로 갈렸는지 알려준다. (예: "같은 표라서, 주인공이 고른 B 코스로")
    // 2026-11-24 버그 점검 M16: 아무도 투표하지 않고 마감됐으면 "같은 표라서"가 아니라 투표가 없었다고 알린다.
    String? reason;
    if (noVotes) {
      reason = '$endName까지 투표가 없어서, 모두의 취향에 가장 잘 맞는 ${best.id} 코스로 정했어요';
    } else if (result.tieBreak case final label?) {
      reason = '${session.voteStalled ? '과반이 없고 ' : ''}같은 표라서, $label ${best.id} 코스로 정했어요';
    }
    // 과반 없이 기다리던 투표를 시간이 지나 정한 경우
    if (reason == null && session.voteStalled) {
      reason = '과반이 없어서, 가장 많이 고른 ${best.id} 코스로 정했어요';
    }
    return (best: best, regenerate: false, reason: reason);
  }

  /// 확정: 코스를 저장하고 참여자 전원의 일정에 등록한다. (한 트랜잭션)
  /// [extraFields]: 확정과 함께 모임 문서에 쓸 것 (의견 받기: 합친 코스로 바꾼 후보·의견 결과)
  Future<void> _confirm(
    GroupSession session,
    GroupCandidate winner,
    List<GroupMember> members, {
    String? reason,
    Map<String, dynamic> extraFields = const {},
  }) async {
    // 장소가 없는 코스는 확정하지 않는다 (2026-12-09: 빈 코스가 모두의 일정에 저장되지 않게)
    if (winner.stops.isEmpty) throw StateError('장소가 없는 코스는 확정할 수 없어요.');
    final ref = _sessions.doc(session.id);
    final courseRef = _firestore.collection('courses').doc();
    final start = session.startTime;
    final endMinutes =
        start.hour * 60 + start.minute + session.durationHours * 60;
    final endTime = TimeOfDay(
      hour: (endMinutes ~/ 60) % 24,
      minute: endMinutes % 60,
    );
    final date = Kst.timestamp(session.date);

    await _transaction((transaction) async {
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
        // 확정 코스를 읽는 사람 명단 (2026-12-09). 모임에서 나가거나 방장이 모임을 지워 참여 기록이 없어져도
        // 일정이 남은 사람은 코스를 계속 본다 (firestore.rules canReadCourse). 예전 코스는 서버가 채운다 (repairSchedules)
        'memberIds': [for (final m in members) m.userId],
        'situation': session.situation,
        'situationNote': session.situationNote,
        'meetingLocation': session.meetingLocation?.toMap(),
        // 일정에서 코스를 고칠 때도 방장이 정한 걷는 시간·이동 방법과 모두의 답을 합친 카페 종류를 지킨다 (FirestoreService.loadCourseFlowData)
        'maxWalkMinutes': session.maxWalkMinutes,
        'transportMode': session.transportMode.name,
        'reachMinutes': session.reachRange.minutes,
        'cafeKind': session.cafeKind,
        'meetingDate': date,
        'startTime': _formatTime(start),
        'durationHours': session.durationHours,
        'headerTitle': winner.title,
        'estimatedDuration': '${session.durationHours}시간',
        'createdAt': FieldValue.serverTimestamp(),
      });

      for (var i = 0; i < winner.stops.length; i++) {
        final stop = winner.stops[i];
        transaction.set(_firestore.collection('course_places').doc(), {
          'userId': session.hostId,
          'courseId': courseRef.id,
          // 2026-11-24 버그 점검 M22: 코스 안 순서 (0부터). 자정을 넘기는 코스도 시각 글자가 아니라 이걸로 정렬한다.
          'order': i,
          'category': stop.category,
          'timeRange': stop.timeRange,
          'name': stop.name,
          'info': stop.info,
          'x': stop.x,
          'y': stop.y,
          'placeUrl': stop.placeUrl,
          // AI가 쓴 추천 이유 (일정 상세에 보인다)
          'reason': stop.reason,
          // 2026-12-07 예약 권장 표시 (일정 상세에서도 [예약 필수])
          if (ReservationHint.ofVerified(stop.verified) case final hint?) 'reserve': hint.code,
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
        ...extraFields,
        'status': GroupStatus.confirmed.name,
        'confirmedCandidateId': winner.id,
        'confirmReason': reason,
        'courseId': courseRef.id,
      });
    });
  }

  // ── 확정 코스 공동 편집 (docs/specs/group_recommend.md 7번, 2026-11-13 변경) ──
  // 한 화면에서 여러 사람의 수정 요청을 각각 찬반하고, 통과한 것만 합쳐 최종 코스로 만든다.
  // 1. 요청: 각자 바꾸고 싶은 대로 고친 코스를 올린다. 한 사람에 하나 (다시 올리면 바뀌고 찬반은 처음부터).
  //    올린 사람은 자동 찬성. 첫 요청부터 10분 동안 받는다.
  // 2. 찬반: 요청마다 찬성이 참여자 과반이면 '통과', 과반이 불가능해지면 '빠짐'. 방장은 투표 없이 통과시킬 수 있다.
  // 3. 반영: 모든 요청이 정해졌거나, 10분이 지났거나, 방장이 '지금 정리'를 누르면 통과한 요청만 칸마다 합쳐 반영한다.
  //    (그때까지 과반이 안 된 요청은 빠진다)
  //    통과한 요청끼리 같은 칸을 다르게 바꾸면: 방장 요청 → 찬성한 사람이 많은 쪽 → 나중에 올린 쪽(최신 의도)
  //    (2026-11-24 버그 점검 M14. 전에는 찬성 수 → 아무도 크게 아쉽지 않은 쪽 → 먼저 올린 쪽이라 방장·나중 요청이 졌다)
  // 4. 방장이 올린 요청은 다른 요청이 찬반 중이어도 바로 반영한다 (H7).
  // 5. 요청은 '편집을 연 때의 코스'(baseStops)에서 바꾼 칸만 반영한다 (H8). 다른 수정이 먼저 반영되면 남은 요청은
  //    새 코스 위에 다시 얹고, 그사이 같은 칸이 바뀌었으면 그 요청은 겹쳐서 빠진다(이유를 남긴다).
  // 6. 순서 바꾸기도 반영한다 (M15). 합친 코스는 최대 3곳 (L8).
  // 반영은 course_places에 새 번호(version)로 장소를 추가하는 방식이다. 일정은 가장 큰 번호만 읽는다.
  // (보안 규칙상 방장이 아닌 참여자는 장소를 지울 수 없지만, 모임 코스에 장소를 추가할 수는 있다)

  /// 수정 요청을 올린다. 이미 올린 요청이 있으면 바꾸고, 찬반은 처음부터 다시 받는다.
  /// [baseStops]·[baseVersion]: 편집을 연 때의 코스와 번호 (2026-11-24 버그 점검 H8).
  /// 그사이 다른 수정이 반영됐으면 바꾼 칸만 지금 코스 위에 얹고, 같은 칸이 바뀌었으면 올리지 않고 알린다.
  /// 방장이 올린 요청은 투표 없이 바로 반영된다 (H7).
  Future<void> proposeCourseEdit({
    required String sessionId,
    required String title,
    required List<GroupStop> stops,
    required List<String> changes,
    List<GroupStop>? baseStops,
    int? baseVersion,
  }) async {
    final user = await _timed(ensureSignedIn());
    final members = await _loadMembers(sessionId);
    final me = members.where((m) => m.userId == user.uid).firstOrNull;
    if (me == null) throw Exception('모임 참여자만 코스를 고칠 수 있어요.');

    await _updateEdits(sessionId, members.length, await _tastesOf(sessionId), startRound: true, (session) {
      if (session.status != GroupStatus.confirmed) throw Exception('확정된 코스만 고칠 수 있어요.');
      final current = session.confirmedCandidate?.stops ?? const <GroupStop>[];
      final now = Kst.now();
      final mine = session.activeProposalOf(user.uid);
      final draft = CourseEditProposal(
        id: now.millisecondsSinceEpoch.toString(),
        byUserId: user.uid,
        byNickname: me.nickname,
        changes: changes,
        title: title,
        stops: stops,
        baseVersion: baseVersion ?? session.courseVersion,
        baseStops: baseStops ?? current,
        approvals: [user.uid],
        rejections: const [],
        // 방장이 올린 요청은 투표 없이 바로 통과하고, 다른 요청이 찬반 중이어도 바로 반영된다.
        status: session.isHost(user.uid) ? CourseEditStatus.accepted : CourseEditStatus.open,
        createdAt: now,
      );

      // 편집을 연 사이 다른 수정이 반영됐으면 지금 코스 위에 다시 얹는다.
      final rebased = rebaseEdit(draft, current, session.courseVersion);
      if (rebased.conflict.isNotEmpty) {
        throw Exception('편집하는 사이 ${rebased.conflict.join('·')}이(가) 먼저 바뀌었어요. 바뀐 코스에서 다시 요청해 주세요.');
      }
      final proposal = rebased.proposal;
      if (proposal == null) throw Exception('지금 코스와 바뀐 곳이 없어요. 장소를 바꾸거나 빼 보세요.');
      return [
        for (final p in session.editProposals)
          if (p.id != mine?.id) p,
        proposal.copyWith(stops: _retimed(session, proposal.stops)),
      ];
    });
  }

  /// 칸이 바뀐 코스의 시간을 다시 나눈다.
  /// 탈것을 고른 모임이면 탈것 구간으로 가는 장소는 타고 가는 시간만큼 늦게 시작한다 ([RideLegs]).
  static List<GroupStop> _retimed(GroupSession session, List<GroupStop> stops) {
    final times = RideLegs.withRides(
      mode: session.transportMode,
      walkLimit: session.walkLimit,
      coords: [
        for (final s in stops)
          s.x == null || s.y == null ? null : CourseApiService.coordinateOf(s.x!, s.y!),
      ],
      times: CourseApiService().timeSlotsFor(
        session.toFlowData(),
        [for (final s in stops) s.category],
      ),
      date: session.date,
      startRide: RideLegs.awayIsRide(session.toFlowData()),
    );
    return [for (var i = 0; i < stops.length; i++) stops[i].withTime(times[i])];
  }

  /// 요청 하나에 찬성(true)·반대(false). 같은 버튼을 다시 누르면 취소된다.
  Future<void> voteCourseEdit({
    required String sessionId,
    required String proposalId,
    required bool approve,
  }) async {
    final user = await _timed(ensureSignedIn());
    final members = await _loadMembers(sessionId);
    if (!members.any((m) => m.userId == user.uid)) throw Exception('모임 참여자만 투표할 수 있어요.');

    await _updateEdits(sessionId, members.length, await _tastesOf(sessionId), (session) {
      // 2026-12-03 최종 방식: 의견 받기로 정한 모임은 확정 뒤 방장이 제안을 받거나 안 받는다 (찬반 없음)
      if (session.opinionFlow) throw Exception('이 모임은 방장이 제안을 받아서 정해요.');
      return [
        for (final p in session.editProposals)
          p.id == proposalId && p.status == CourseEditStatus.open ? p.withVote(user.uid, approve: approve) : p,
      ];
    });
  }

  /// 방장: 이 요청을 투표 없이 통과 / 올린 사람: 요청 취소
  /// 의견 받기 모임(2026-12-03 최종 방식)은 방장이 다른 사람의 제안을 안 받을 수도 있다 (빠짐 + 이유).
  Future<void> closeCourseEdit({
    required String sessionId,
    required String proposalId,
    required bool apply,
  }) async {
    final user = await _timed(ensureSignedIn());
    final members = await _loadMembers(sessionId);
    await _updateEdits(sessionId, members.length, await _tastesOf(sessionId), (session) {
      final proposal = session.editProposals.where((p) => p.id == proposalId).firstOrNull;
      if (proposal == null || !proposal.isActive) return session.editProposals;
      if (apply && !session.isHost(user.uid)) throw Exception('방장만 바로 통과시킬 수 있어요.');
      final declined =
          !apply && session.opinionFlow && session.isHost(user.uid) && proposal.byUserId != user.uid;
      if (!apply && !declined && proposal.byUserId != user.uid) throw Exception('올린 사람만 취소할 수 있어요.');
      final status = apply
          ? CourseEditStatus.accepted
          : declined
              ? CourseEditStatus.rejected
              : CourseEditStatus.cancelled;
      return [
        for (final p in session.editProposals)
          p.id == proposalId
              ? p.copyWith(status: status, note: declined ? declinedNote : null)
              : p,
      ];
    });
  }

  /// 방장이 받지 않은 제안에 남기는 말 (올린 사람 화면에 보인다)
  static const declinedNote = '방장이 이번 제안은 받지 않았어요.';

  /// 방장: 마감을 기다리지 않고 지금 정리한다 (통과한 요청만 반영, 아직 안 정해진 요청은 빠진다).
  Future<void> finishCourseEdits(String sessionId) async {
    final user = await _timed(ensureSignedIn());
    final members = await _loadMembers(sessionId);
    await _updateEdits(sessionId, members.length, await _tastesOf(sessionId), force: true, (session) {
      if (!session.isHost(user.uid)) throw Exception('방장만 지금 정리할 수 있어요.');
      return session.editProposals;
    });
  }

  /// 코스 편집 화면에 넘길 약속 정보: 모임 시간·장소·구성 + 모두의 설문을 합친 취향
  /// (다시 추천·직접 찾기가 모두의 취향과 못 먹는 것·피할 것을 지키게)
  Future<CourseFlowData> courseEditFlowData(GroupSession session) async {
    final flow = session.toFlowData();
    void addAll(List<String> target, Iterable<String> values) {
      for (final v in values) {
        if (!target.contains(v)) target.add(v);
      }
    }

    final answers = await _loadAnswers(session.id);
    final dietaryNotes = <String>[];
    for (final a in answers) {
      final p = a.preferences;
      addAll(flow.foodTypes, p.foodTypes);
      addAll(flow.activities, p.activities);
      addAll(flow.priorities, p.priorities);
      addAll(flow.avoidFactors, p.avoidFactors);
      addAll(flow.dietaryRestrictions, p.dietaryRestrictions);
      if (p.dietaryNote.trim().isNotEmpty) addAll(dietaryNotes, [p.dietaryNote.trim()]);
    }
    // 칸별 자리 조건은 처음 후보와 같은 방법으로 합친다 (칸마다 가장 많이 고른 것, 주인공 2배, 공통 조건은 한 명이라도)
    flow.conditions.addAll(GroupRecommendService.mergeConditions(
      [
        ...answers.where((a) => a.userId == session.honoreeId),
        ...answers.where((a) => a.userId != session.honoreeId),
      ],
      flow.courseSlots.isEmpty ? const ['식사', '카페', '활동'] : flow.courseSlots,
      (a) => a.userId == session.honoreeId ? 2.0 : 1.0,
    ));
    // 확정 뒤 다시 추천·채팅 수정도 처음 후보와 같은 예산(가장 낮은 사람)·못 먹는 것 메모를 지킨다
    flow.budget = GroupRecommendService.lowestBudget(answers);
    flow.dietaryNote = dietaryNotes.join(', ');
    flow.withWhom.add('단체 모임');
    return flow;
  }

  /// 같은 칸을 다르게 바꾼 요청끼리 비교할 때 쓰는 취향 (설문 답)
  Future<List<MemberTaste>> _tastesOf(String sessionId) async => [
        for (final a in await _loadAnswers(sessionId))
          MemberTaste(
            foods: a.preferences.foodTypes,
            conditions: a.preferences.conditions,
            activities: a.preferences.activities,
            avoid: a.preferences.avoidFactors,
            dietary: a.preferences.dietaryRestrictions,
          ),
      ];

  /// 공동 편집을 한 번에 처리한다 (한 트랜잭션):
  /// [change]로 요청 목록을 바꾸고(올리기·찬반·취소) → 요청마다 통과/빠짐을 정하고 →
  /// 끝났으면 통과한 것을, 아직이면 방장 요청만(H7) 합쳐 반영하고 → 남은 요청은 새 코스 위에 다시 얹는다(H8).
  Future<void> _updateEdits(
    String sessionId,
    int memberCount,
    List<MemberTaste> tastes,
    List<CourseEditProposal> Function(GroupSession session) change, {
    bool startRound = false,
    bool force = false,
  }) async {
    final ref = _sessions.doc(sessionId);
    await _transaction((transaction) async {
      final session = GroupSession.fromDoc(await transaction.get(ref));
      final proposals = change(session);
      // 2026-12-03 최종 방식: 의견 받기로 정한 모임은 확정 뒤 방장이 정한다 (마감·찬반 없이 방장이 받은 제안만 반영)
      final hostDecides = session.opinionFlow;
      final until = hostDecides ? null : editRoundUntilFor(session, startRound: startRound);
      final round = settleEditRound(
        proposals,
        memberCount,
        courseVersion: session.courseVersion,
        timeUp: until != null && Kst.now().isAfter(until),
        force: force,
        hostId: session.hostId,
        hostDecides: hostDecides,
      );

      // 아직 찬반 중인 요청이 있을 때만 마감을 남긴다.
      Timestamp? untilFor(List<CourseEditProposal> list) =>
          !round.done && list.any((p) => p.isActive) && until != null ? Kst.timestamp(until) : null;

      final winner = session.confirmedCandidate;
      final courseId = session.courseId;
      if (round.accepted.isEmpty || winner == null || courseId == null) {
        transaction.update(ref, {
          'editProposals': [for (final p in round.proposals) p.toMap()],
          'editRoundUntil': untilFor(round.proposals),
        });
        return;
      }

      // 통과한 요청을 칸마다 합쳐 새 코스. 칸·순서가 바뀌었을 수 있으니 시간을 다시 나눈다.
      final merged = mergeEdits(winner.stops, round.accepted, tastes: tastes, hostId: session.hostId);
      final conflictLines = <String>[];
      var result = [
        for (final p in round.proposals)
          if (round.accepted.any((a) => a.id == p.id))
            merged.conflicts.containsKey(p.id)
                ? _dropForConflict(p, merged.conflicts[p.id]!, conflictLines)
                : p.copyWith(status: CourseEditStatus.applied)
          else
            p,
      ];

      if (describeEdit(winner.stops, merged.stops).isEmpty) {
        // 실제로 바뀐 곳이 없으면 코스 번호는 그대로 (이미 같은 코스)
        transaction.update(ref, {
          'editProposals': [for (final p in result) p.toMap()],
          'editRoundUntil': untilFor(result),
          if (conflictLines.isNotEmpty) 'lastEditChanges': conflictLines,
        });
        return;
      }

      final stops = _retimed(session, merged.stops);
      final version = session.courseVersion + 1;
      // 장소가 바뀌었으면 코스 이름도 고친 코스의 느낌으로 다시 짓는다 (빠진 가게 이름이 이름에 남지 않게, 2026-11-25)
      final title = editedTitle(session, winner, stops);
      for (var i = 0; i < stops.length; i++) {
        final stop = stops[i];
        transaction.set(_firestore.collection('course_places').doc(), {
          'userId': session.hostId,
          'courseId': courseId,
          'version': version,
          // 2026-11-24 버그 점검 M22: 코스 안 순서 (0부터)
          'order': i,
          'category': stop.category,
          'timeRange': stop.timeRange,
          'name': stop.name,
          'info': stop.info,
          'x': stop.x,
          'y': stop.y,
          'placeUrl': stop.placeUrl,
          'reason': stop.reason,
          if (ReservationHint.ofVerified(stop.verified) case final hint?) 'reserve': hint.code,
          // 이 번호 코스의 이름. 방장이 아닌 참여자는 courses 문서를 고칠 수 없어서(보안 규칙) 장소와 함께 적고,
          // 일정은 가장 큰 번호 장소에 적힌 이름을 쓴다 (FirestoreService.scheduleTitleOf)
          'courseTitle': title,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }

      // 아직 찬반 중이거나 통과만 한 요청은 새 코스 위에 다시 얹는다 (H7·H8). 같은 칸이 바뀌었으면 빠진다.
      // 기준 코스가 없는 예전 요청은 이번 반영 전 코스(그 요청의 코스 번호)를 기준으로 본다.
      result = [
        for (final p in result)
          _rebaseRemaining(
            session,
            p.isActive && p.baseStops.isEmpty ? p.copyWith(baseStops: winner.stops) : p,
            stops,
            version,
            conflictLines,
          ),
      ];

      transaction.update(ref, {
        'courseVersion': version,
        'lastEditChanges': [...merged.changes, ...conflictLines],
        'candidates': [
          for (final c in session.candidates)
            (c.id == session.confirmedCandidateId ? _editedCandidate(c, stops, title) : c).toMap(),
        ],
        'editProposals': [for (final p in result) p.toMap()],
        'editRoundUntil': untilFor(result),
      });
    });
  }

  /// 수정 요청 반대 마감 (2026-11-26): 새 요청을 올리면([startRound]) 그 요청도 [GroupSession.editRoundWindow]를
  /// 온전히 받게 늘린다 (예전에는 첫 요청부터 10분이라 늦게 올린 요청은 몇 분밖에 못 받았다). 약속 시각은 넘기지 않는다.
  static DateTime? editRoundUntilFor(GroupSession session, {required bool startRound, DateTime? now}) {
    final current = session.editRoundUntil;
    if (!startRound) return current;
    final at = now ?? Kst.now();
    var until = at.add(GroupSession.editRoundWindow);
    if (current != null && current.isAfter(until)) until = current;
    final meeting = session.meetingStart;
    if (until.isAfter(meeting) && meeting.isAfter(at.add(const Duration(minutes: 5)))) until = meeting;
    return until;
  }

  /// 겹쳐서 빠진 요청: 빠짐 + 이유 (올린 사람 화면과 '최근에 바뀐 곳'에 보인다)
  static CourseEditProposal _dropForConflict(
    CourseEditProposal p,
    List<String> slots,
    List<String> lines,
  ) {
    final what = slots.join('·');
    lines.add('${p.byNickname}님 요청은 그사이 $what이(가) 먼저 바뀌어서 빠졌어요');
    return p.copyWith(
      status: CourseEditStatus.rejected,
      note: '그사이 $what이(가) 먼저 바뀌어서 빠졌어요. 바뀐 코스에서 다시 요청해 주세요.',
    );
  }

  /// 반영되지 않고 남은 요청을 새 코스([stops], [version]번) 위에 다시 얹는다.
  static CourseEditProposal _rebaseRemaining(
    GroupSession session,
    CourseEditProposal p,
    List<GroupStop> stops,
    int version,
    List<String> lines,
  ) {
    if (!p.isActive) return p;
    final rebased = rebaseEdit(p, stops, version);
    if (rebased.conflict.isNotEmpty) return _dropForConflict(p, rebased.conflict, lines);
    final proposal = rebased.proposal;
    // 바꾸려던 대로 이미 바뀌었으면 반영된 것으로 본다.
    if (proposal == null) return p.copyWith(status: CourseEditStatus.applied);
    return proposal.copyWith(stops: _retimed(session, proposal.stops));
  }

  /// 고친 모임 코스의 이름 (2026-11-25).
  /// 장소가 빠지거나 바뀌거나 더해지거나 순서가 바뀌면, 처음 AI가 쓴 이름에 없는 곳이 남지 않게
  /// 고친 코스의 느낌으로 다시 짓는다 ("카페와 산책으로 채운 저녁", [CourseTitle.build]).
  static String editedTitle(GroupSession session, GroupCandidate winner, List<GroupStop> stops) {
    // 모임은 '단체 모임'으로 본다 (courseEditFlowData와 같이. '데이트'는 연인일 때만 끝말로 쓴다)
    final data = session.toFlowData()..withWhom.add('단체 모임');
    return CourseTitle.afterEdit(
      title: winner.title,
      before: [for (final s in winner.stops) s.name],
      after: [for (final s in stops) s.name],
      data: data,
      stops: [for (final s in stops) (category: s.category, info: s.info, timeRange: s.timeRange)],
    );
  }

  /// 내가 참여했던 다른 모임 중 확정된 곳의 사람별 만족도 (최근에 들어간 [limit]곳까지, 2026-12-08 돌아가며 챙기기).
  /// 내 참여 기록과 모임 문서만 읽는다 (지금 규칙 그대로). 못 읽으면 빈 목록이라 코스는 그대로 짠다.
  Future<List<Map<String, double>>> _pastConfirmedSatisfactions(String sessionId, {int limit = 20}) async {
    final me = currentUserId;
    if (me == null) return const [];
    try {
      final mine = await _members.where('userId', isEqualTo: me).get().timeout(const Duration(seconds: 3));
      final joined = [
        for (final doc in mine.docs)
          if (GroupMember.fromMap(doc.data()) case final m when m.sessionId.isNotEmpty && m.sessionId != sessionId) m,
      ]..sort((a, b) => b.joinedAt.compareTo(a.joinedAt));
      final docs = await Future.wait([
        for (final m in joined.take(limit)) _sessions.doc(m.sessionId).get(),
      ]).timeout(const Duration(seconds: 3));
      return confirmedSatisfactions([for (final d in docs) if (d.exists) GroupSession.fromDoc(d)]);
    } catch (e) {
      debugPrint('지난 모임 만족도를 못 읽었다 (돌아가며 챙기기 없이 짠다): $e');
      return const [];
    }
  }

  /// 확정된 모임마다 확정 코스의 사람별 만족도. 확정 뒤 코스를 고쳐서 만족도가 지워진 모임([_editedCandidate])은 뺀다.
  static List<Map<String, double>> confirmedSatisfactions(Iterable<GroupSession> sessions) => [
        for (final s in sessions)
          if (s.status == GroupStatus.confirmed)
            if (s.candidates.where((c) => c.id == s.confirmedCandidateId).firstOrNull?.satisfaction
                case final satisfaction? when satisfaction.isNotEmpty)
              satisfaction,
      ];

  /// 고친 코스를 반영한 확정 후보. 이름은 [editedTitle]로 다시 지은 것.
  /// 2026-11-24 버그 점검 L8: 친구별 만족도·AI 이유·소개는 처음 코스 기준이라 지운다 (화면은 지워지면 숨긴다).
  /// 도보 시간은 새 코스로 다시 잰다.
  static GroupCandidate _editedCandidate(GroupCandidate c, List<GroupStop> stops, String title) => GroupCandidate(
        id: c.id,
        title: title,
        stops: stops,
        satisfaction: const {},
        score: c.score,
        walkMinutes: GroupRecommendService.walkMinutesOfStops(stops),
        summary: '',
        reasons: const {},
        criterion: c.criterion,
        aiGenerated: c.aiGenerated,
        notice: c.notice,
      );

  /// 수정 요청 정리 (지금 코스 번호의 요청만 본다)
  /// - 찬반 중인 요청: 찬성이 참여자 과반 → 바로 통과, 절반 이상 반대 → 바로 빠짐
  /// - 시간이 다 되면([timeUp]) 아직 찬반 중인 요청은 반대가 찬성보다 많지 않으면 통과, 아니면 빠짐
  ///   (2026-11-26 모임 시나리오 시험: 과반 찬성을 기다리면 요청 대부분이 아무도 반대하지 않았는데 시간이 다 돼서 빠졌다.
  ///   이제 반대하는 사람만 누르면 된다. 같으면 지금 코스 그대로)
  /// - 그사이 코스가 바뀌어 맞지 않는 요청 → 빠짐 (남은 요청은 반영할 때 새 코스 번호로 다시 얹어서 보통은 없다)
  /// - [done]: 모든 요청이 통과·빠짐으로 정해졌거나, 시간이 다 됐거나([timeUp]), 방장이 정리했을 때([force]).
  ///   방장이 정리하면 아직 찬반 중인 요청은 빠지고, [accepted]에 반영할 요청이 담긴다.
  /// - 2026-11-24 버그 점검 H7: 아직 끝나지 않았어도 방장([hostId])이 올린 통과 요청은 [accepted]에 담아 바로 반영한다.
  static ({List<CourseEditProposal> proposals, List<CourseEditProposal> accepted, bool done}) settleEditRound(
    List<CourseEditProposal> proposals,
    int memberCount, {
    required int courseVersion,
    bool timeUp = false,
    bool force = false,
    String? hostId,
    bool hostDecides = false,
  }) {
    // 2026-12-03 최종 방식(의견 받기 모임): 찬반·마감 없이 방장이 받은(통과) 제안만 바로 반영하고,
    // 아직 방장이 정하지 않은 제안은 그대로 기다린다. 그사이 코스가 바뀌어 맞지 않는 제안만 빠진다.
    if (hostDecides) {
      final settled = [
        for (final p in proposals)
          p.isActive && p.baseVersion != courseVersion ? p.copyWith(status: CourseEditStatus.rejected) : p,
      ];
      return (
        proposals: settled,
        accepted: [
          for (final p in settled)
            if (p.status == CourseEditStatus.accepted) p,
        ],
        done: !settled.any((p) => p.status == CourseEditStatus.open),
      );
    }
    final needed = CourseEditProposal.needed(memberCount);
    CourseEditProposal settle(CourseEditProposal p) {
      if (!p.isActive) return p;
      if (p.baseVersion != courseVersion) return p.copyWith(status: CourseEditStatus.rejected);
      if (p.status != CourseEditStatus.open) return p;
      if (p.approvals.length >= needed) return p.copyWith(status: CourseEditStatus.accepted);
      if (CourseEditProposal.cannotPass(rejections: p.rejections.length, memberCount: memberCount)) {
        return p.copyWith(status: CourseEditStatus.rejected);
      }
      return p;
    }

    var settled = proposals.map(settle).toList();
    final active = settled.where((p) => p.isActive).toList();
    final done = active.isNotEmpty &&
        (timeUp || force || active.every((p) => p.status == CourseEditStatus.accepted));
    if (done) {
      // 시간이 다 됐으면 반대가 더 많지 않은 요청은 통과, 방장이 먼저 정리했으면 아직 찬반 중인 요청은 빠진다
      settled = [
        for (final p in settled)
          p.status == CourseEditStatus.open
              ? p.copyWith(
                  status: timeUp && !force && p.passesAtDeadline ? CourseEditStatus.accepted : CourseEditStatus.rejected)
              : p,
      ];
    }
    return (
      proposals: settled,
      accepted: [
        for (final p in settled)
          if (p.status == CourseEditStatus.accepted && (done || (hostId != null && p.byUserId == hostId))) p,
      ],
      done: done,
    );
  }

  /// 통과한 수정 요청을 칸(식사·카페·활동·술집)마다 합친다. [base]: 지금 코스
  /// - 요청마다 그 요청의 기준 코스(baseStops, 예전 요청은 [base])에서 바꾼 칸만 본다:
  ///   바꾸기(새 장소) / 빼기 / 추가 / 순서 바꾸기. 아무도 건드리지 않은 칸은 그대로. (2026-11-24 버그 점검 H8·M15)
  /// - 그사이 [base]에서 그 칸(또는 순서)이 다르게 바뀌었으면 그 요청은 통째로 빠진다 → [conflicts] (요청 id → 칸)
  /// - 같은 칸을 서로 다르게 바꿨으면: 방장 요청([hostId]) → 찬성한 사람이 많은 쪽 → 나중에 올린 쪽(최신 의도)
  ///   → 아무도 크게 아쉽지 않은 쪽(빼기는 0.5로 본다). (M14)
  /// - 순서는 순서를 바꾼 요청 중 위 순서로 앞선 요청을 따른다. 없으면 지금 순서. 추가한 칸은 그 요청에서의 자리에.
  /// - 최대 3곳 (L8): 넘치면 뒤로 밀린 '추가'부터 빼고([dropped]) 알린다. 한 곳도 안 남으면 첫 칸은 남긴다.
  static ({
    List<GroupStop> stops,
    List<String> changes,
    Map<String, List<String>> conflicts,
    List<String> dropped,
  }) mergeEdits(
    List<GroupStop> base,
    List<CourseEditProposal> accepted, {
    List<MemberTaste> tastes = const [],
    String? hostId,
  }) {
    const removeKey = '';
    const orderKey = '순서';
    String slot(GroupStop s) => CourseApiService.slotOf(s.category);
    Map<String, GroupStop> bySlot(List<GroupStop> stops) => {for (final s in stops) slot(s): s};
    List<String> slotsOf(List<GroupStop> stops) => [for (final s in stops) slot(s)];
    String seqOf(List<String> slots, Set<String> keep) => [for (final s in slots) if (keep.contains(s)) s].join('|');

    final baseBySlot = bySlot(base);
    final baseOrder = slotsOf(base);

    // 칸 → 선택지(새 장소 이름, 빼기는 '') → (그 장소, 그렇게 바꾼 요청들)
    final wishes = <String, Map<String, (GroupStop?, List<CourseEditProposal>)>>{};
    final reorders = <CourseEditProposal>[];
    final conflicts = <String, List<String>>{};

    for (final p in accepted) {
      final from = p.baseStops.isEmpty ? base : p.baseStops;
      final fromBySlot = bySlot(from);
      final mine = bySlot(p.stops);
      final changed = <String>[];
      final clash = <String>[];
      for (final key in {...fromBySlot.keys, ...mine.keys}) {
        final before = fromBySlot[key]?.name;
        final after = mine[key]?.name;
        if (before == after) continue;
        final now = baseBySlot[key]?.name;
        if (now == after) continue; // 이미 그렇게 바뀌어 있다
        if (now != before) {
          clash.add(key); // 편집을 연 사이 같은 칸이 다르게 바뀌었다
          continue;
        }
        changed.add(key);
      }
      // 이 요청이 남긴 원래 칸끼리의 순서가 기준 코스와 다르면 순서 바꾸기
      final common = {for (final k in fromBySlot.keys) if (mine.containsKey(k)) k};
      final reordered = seqOf(slotsOf(from), common) != seqOf(slotsOf(p.stops), common);
      if (reordered) {
        final kept = {for (final k in common) if (baseBySlot.containsKey(k)) k};
        if (seqOf(slotsOf(from), kept) != seqOf(baseOrder, kept)) clash.add(orderKey);
      }
      if (clash.isNotEmpty) {
        conflicts[p.id] = clash;
        continue;
      }
      for (final key in changed) {
        final after = mine[key];
        final choice = after?.name ?? removeKey;
        final options = wishes.putIfAbsent(key, () => {});
        options[choice] = (after, [...?options[choice]?.$2, p]);
      }
      if (reordered) reorders.add(p);
    }

    // 요청 묶음끼리 앞서는 순서: 방장 요청 → 찬성한 사람 수 → 나중에 올린 쪽 (앞서면 음수)
    bool byHost(List<CourseEditProposal> ps) => hostId != null && ps.any((p) => p.byUserId == hostId);
    int supporters(List<CourseEditProposal> ps) => {for (final p in ps) ...p.approvals}.length;
    DateTime latest(List<CourseEditProposal> ps) =>
        ps.map((p) => p.createdAt).reduce((a, b) => a.isAfter(b) ? a : b);
    int compareGroups(List<CourseEditProposal> a, List<CourseEditProposal> b) {
      final host = (byHost(b) ? 1 : 0).compareTo(byHost(a) ? 1 : 0);
      if (host != 0) return host;
      final support = supporters(b).compareTo(supporters(a));
      if (support != 0) return support;
      return latest(b).compareTo(latest(a));
    }

    // 이 장소에서 가장 아쉬운 사람의 만족도 (빼기·취향 없음은 0.5)
    double lowest(GroupStop? stop) {
      if (stop == null || tastes.isEmpty) return 0.5;
      final stops = [
        (
          slot: slot(stop),
          category: stop.info,
          name: stop.name,
          price: GroupRecommendService.priceRankOf(stop.verified),
          busy: GroupRecommendService.busyOf(stop.verified),
          verified: stop.verified,
        ),
      ];
      return tastes
          .map((t) => GroupRecommendService.memberSatisfaction(t, stops, walkMinutes: 0))
          .reduce((a, b) => a < b ? a : b);
    }

    final chosen = <String, String>{};
    for (final MapEntry(key: key, value: options) in wishes.entries) {
      final ranked = options.entries.toList()
        ..sort((a, b) {
          final byGroup = compareGroups(a.value.$2, b.value.$2);
          if (byGroup != 0) return byGroup;
          return lowest(b.value.$1).compareTo(lowest(a.value.$1));
        });
      chosen[key] = ranked.first.key;
    }

    List<CourseEditProposal> chosenBy(String key) => wishes[key]![chosen[key]]!.$2;
    String who(String key) => chosenBy(key).map((p) => p.byNickname).join('·');
    GroupStop chosenStop(String key) => wishes[key]![chosen[key]]!.$1!;

    // 칸마다 결과: 원래 칸(그대로·바꾸기), 빼기, 추가 (추가는 앞서는 요청부터, 최대 3곳까지)
    final result = <String, GroupStop>{};
    final removed = <String>[];
    for (final s in base) {
      final key = slot(s);
      final choice = chosen[key];
      if (choice == null) {
        result[key] = s;
      } else if (choice == removeKey) {
        removed.add(key);
      } else {
        result[key] = chosenStop(key);
      }
    }
    final additions = [
      for (final MapEntry(key: key, value: choice) in chosen.entries)
        if (!baseBySlot.containsKey(key) && choice != removeKey) key,
    ]..sort((a, b) => compareGroups(chosenBy(a), chosenBy(b)));
    final dropped = <String>[];
    for (final key in additions) {
      if (result.length >= CourseApiService.maxStops) {
        dropped.add(key);
      } else {
        result[key] = chosenStop(key);
      }
    }
    // 다 빠지면 코스가 비니 첫 칸은 남긴다
    String? keptBack;
    if (result.isEmpty && base.isNotEmpty) {
      keptBack = slot(base.first);
      result[keptBack] = base.first;
      removed.remove(keptBack);
    }

    // 순서: 순서를 바꾼 요청 중 앞서는 요청의 순서, 없으면 지금 순서
    reorders.sort((a, b) => compareGroups([a], [b]));
    final orderBy = reorders.firstOrNull;
    final reference = orderBy == null ? baseOrder : slotsOf(orderBy.stops);
    final placed = [for (final k in reference) if (result.containsKey(k)) k];
    // 기준 순서에 없는 칸(다른 요청이 추가한 칸 등)은 원래 있던 순서에서 바로 앞 칸 뒤에 넣는다
    for (final key in result.keys) {
      if (placed.contains(key)) continue;
      final seq = baseBySlot.containsKey(key) ? baseOrder : slotsOf(chosenBy(key).first.stops);
      var at = 0;
      for (var j = seq.indexOf(key) - 1; j >= 0; j--) {
        final k = placed.indexOf(seq[j]);
        if (k >= 0) {
          at = k + 1;
          break;
        }
      }
      placed.insert(at, key);
    }
    final stops = [for (final k in placed) result[k]!];

    // 바뀐 내용 한 줄씩 (누가 바꿨는지)
    final changes = <String>[
      for (final s in base)
        if (removed.contains(slot(s)))
          '${slot(s)} 빼기 (${s.name}) · ${who(slot(s))}'
        else if (chosen[slot(s)] case final choice? when choice != removeKey)
          '${slot(s)}: ${s.name} → ${result[slot(s)]!.name} · ${who(slot(s))}',
      for (final k in placed)
        if (!baseBySlot.containsKey(k)) '$k 추가 (${result[k]!.name}) · ${who(k)}',
      for (final k in dropped)
        '$k 추가는 코스가 최대 ${CourseApiService.maxStops}곳이라 빠졌어요 (${chosenStop(k).name}) · ${who(k)}',
    ];
    final keptBase = {for (final k in placed) if (baseBySlot.containsKey(k)) k};
    if (seqOf(baseOrder, keptBase) != seqOf(placed, keptBase)) {
      changes.add('순서 바꾸기: ${placed.join(' → ')}${orderBy == null ? '' : ' · ${orderBy.byNickname}'}');
    }
    if (keptBack != null) changes.add('코스에는 한 곳은 있어야 해서 $keptBack은(는) 남겼어요');

    return (stops: stops, changes: changes, conflicts: conflicts, dropped: dropped);
  }

  /// 2026-11-24 버그 점검 H8: 요청 [p]를 지금 코스 [current]([version]번) 위에 다시 얹는다.
  /// p가 기준 코스(baseStops)에서 바꾼 칸만 current에 적용한다. (합치기와 같은 규칙)
  /// - conflict: 그사이 같은 칸(또는 순서)이 다르게 바뀌었거나, 코스가 이미 3곳이라 넣을 수 없는 칸
  /// - proposal: 새 코스 기준으로 다시 얹은 요청 (기준 코스·번호·바뀐 내용도 새로). 바꿀 게 안 남았으면 null
  static ({CourseEditProposal? proposal, List<String> conflict}) rebaseEdit(
    CourseEditProposal p,
    List<GroupStop> current,
    int version,
  ) {
    final merged = mergeEdits(current, [p]);
    final clash = merged.conflicts[p.id] ?? merged.dropped;
    if (clash.isNotEmpty) return (proposal: null, conflict: clash);
    final changes = describeEdit(current, merged.stops);
    if (changes.isEmpty) return (proposal: null, conflict: const <String>[]);
    return (
      proposal: p.copyWith(stops: merged.stops, baseStops: current, baseVersion: version, changes: changes),
      conflict: const <String>[],
    );
  }

  /// 두 코스를 칸마다 비교해 무엇이 바뀌었는지 한 줄씩 (합치기와 같은 기준, 2026-11-24 버그 점검 H8)
  /// 예: "카페: 스타벅스 → 블루보틀", "활동 빼기 (서울숲)", "술집 추가 (와인바)", "순서 바꾸기: 카페 → 식사 → 활동"
  static List<String> describeEdit(List<GroupStop> before, List<GroupStop> after) => describeSlots(
        [for (final s in before) (s.category, s.name)],
        [for (final s in after) (s.category, s.name)],
      );

  /// [describeEdit]의 바탕: (장소 종류, 이름) 목록끼리 비교
  static List<String> describeSlots(List<(String, String)> before, List<(String, String)> after) {
    String slot(String category) => CourseApiService.slotOf(category);
    final old = {for (final (c, n) in before) slot(c): n};
    final now = {for (final (c, n) in after) slot(c): n};
    final changes = <String>[];
    for (final (c, n) in before) {
      final next = now[slot(c)];
      if (next == null) {
        changes.add('${slot(c)} 빼기 ($n)');
      } else if (next != n) {
        changes.add('${slot(c)}: $n → $next');
      }
    }
    for (final (c, n) in after) {
      if (!old.containsKey(slot(c))) changes.add('${slot(c)} 추가 ($n)');
    }
    // 남은 칸끼리 순서가 바뀌었는지
    final common = {for (final k in old.keys) if (now.containsKey(k)) k};
    String seq(List<(String, String)> list) =>
        [for (final (c, _) in list) if (common.contains(slot(c))) slot(c)].join('|');
    if (seq(before) != seq(after)) {
      changes.add('순서 바꾸기: ${[for (final (c, _) in after) slot(c)].join(' → ')}');
    }
    return changes;
  }

  /// 모임 참여자를 한 번 읽는다 (일정 상세의 '코스는 방장 ○○님이 고쳐요'·방장 편집 안내의 이름, 2026-12-08)
  Future<List<GroupMember>> loadMembers(String sessionId) => _loadMembers(sessionId);

  Future<List<GroupMember>> _loadMembers(String sessionId) async {
    final snapshot = await _timed(_members.where('sessionId', isEqualTo: sessionId).get());
    return snapshot.docs.map((doc) => GroupMember.fromMap(doc.data())).toList();
  }

  static bool _isClosed(GroupSession session) =>
      session.status == GroupStatus.confirmed ||
      session.status == GroupStatus.cancelled ||
      session.isPast;

  /// 강제 마감까지 아무도 응답하지 않은 모임을 취소한다. (설문 중일 때만)
  Future<void> _cancel(String sessionId) {
    final ref = _sessions.doc(sessionId);
    return _transaction((transaction) async {
      final doc = await transaction.get(ref);
      final session = GroupSession.fromDoc(doc);
      // 그사이 약속 시각·응답 마감이 바뀌었을 수 있어서 트랜잭션 안에서 다시 확인한다 (H6, G7: 방장 마감이 더 늦으면 그 마감)
      if (session.status != GroupStatus.collecting ||
          !Kst.now().isAfter(surveyForcedEnd(session)) ||
          !canCancelForNoResponse(session)) {
        return;
      }
      transaction.update(ref, {
        'status': GroupStatus.cancelled.name,
        'cancelledAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// 방장: 주인공 지정/해제 (null이면 해제)
  Future<void> setHonoree(String sessionId, String? userId) {
    return _timed(_sessions.doc(sessionId).update({'honoreeId': userId}));
  }

  // ── 예약 담당 (2026-12-07, docs/specs/reservation.md 4절) ──
  // 확정 코스에서 예약이 필요한 곳을 한 사람이 맡고, 마치면 표시한다. 예약은 네이버 지도·카카오맵·전화로 한다.
  // 동시에 두 사람이 누르면 트랜잭션이 먼저 저장한 사람을 남기고 나중 사람에게는 taken을 돌려준다.

  /// [stop] 예약을 내가 맡는다. 다른 사람이 이미 맡았으면 [ReservationClaim.taken].
  /// [takeOver]: 방장이 맡은 사람 대신 하기 (맡은 사람이 연락이 안 될 때). 방장이 아니면 무시한다.
  /// 이미 예약을 마친 곳은 방장도 넘겨받지 않는다.
  Future<ReservationClaim> claimReservation(
    String sessionId,
    GroupStop stop, {
    required String nickname,
    bool takeOver = false,
  }) async {
    final user = await _timed(ensureSignedIn());
    final ref = _sessions.doc(sessionId);
    return _transaction((transaction) async {
      final snapshot = await transaction.get(ref);
      if (!snapshot.exists) throw Exception('모임을 찾을 수 없어요.');
      final session = GroupSession.fromDoc(snapshot);
      final now = session.reservationOf(stop);
      if (now != null && !now.isMine(user.uid) && (now.done || !(takeOver && session.isHost(user.uid)))) {
        return ReservationClaim.taken;
      }
      // 이미 내가 맡았으면 그대로 둔다 (마친 표시를 지우지 않게)
      if (now != null && now.isMine(user.uid)) return ReservationClaim.ok;
      transaction.update(ref, <Object, Object?>{
        FieldPath(['reservations', stop.reservationKey]): {
          ...GroupReservation(userId: user.uid, nickname: nickname, place: stop.name).toMap(),
          'at': FieldValue.serverTimestamp(),
        },
      });
      return ReservationClaim.ok;
    });
  }

  /// 내가 맡은 예약을 마쳤다고([done] true) 또는 아직이라고(false) 표시한다. 내가 맡은 게 아니면 false.
  Future<bool> markReservation(String sessionId, GroupStop stop, {required bool done}) async {
    final user = await _timed(ensureSignedIn());
    final ref = _sessions.doc(sessionId);
    return _transaction((transaction) async {
      final snapshot = await transaction.get(ref);
      if (!snapshot.exists) throw Exception('모임을 찾을 수 없어요.');
      final now = GroupSession.fromDoc(snapshot).reservationOf(stop);
      if (now == null || !now.isMine(user.uid)) return false;
      if (now.done == done) return true;
      transaction.update(ref, <Object, Object?>{
        FieldPath(['reservations', stop.reservationKey, 'status']): done ? 'done' : 'doing',
        FieldPath(['reservations', stop.reservationKey, 'at']): FieldValue.serverTimestamp(),
      });
      return true;
    });
  }

  /// 예약 맡기를 그만둔다 (내 것, 또는 방장은 누구 것이든). 아무도 안 맡았거나 내 권한이 아니면 false.
  Future<bool> releaseReservation(String sessionId, GroupStop stop) async {
    final user = await _timed(ensureSignedIn());
    final ref = _sessions.doc(sessionId);
    return _transaction((transaction) async {
      final snapshot = await transaction.get(ref);
      if (!snapshot.exists) throw Exception('모임을 찾을 수 없어요.');
      final session = GroupSession.fromDoc(snapshot);
      final now = session.reservationOf(stop);
      if (now == null || !(now.isMine(user.uid) || session.isHost(user.uid))) return false;
      transaction.update(ref, <Object, Object?>{
        FieldPath(['reservations', stop.reservationKey]): FieldValue.delete(),
      });
      return true;
    });
  }

  /// 2026-11-25 사용 테스트 G9: 2명 모임인지 (예상 인원 2명이거나 지금 참여한 사람이 2명).
  /// 이때는 '술자리'를 누가 골랐는지 알리지 않아도 서로 알 수 있다. 예상은 2명인데 3명이 들어왔으면 2명 모임이 아니다.
  /// [memberCount]: 지금 참여한 사람 수 (모르면 null, 예상 인원만 본다)
  static bool isTwoPersonGroup(GroupSession session, {int? memberCount}) {
    if (memberCount == 2) return true;
    return session.expectedCount <= 2 && (memberCount ?? 0) <= 2;
  }

  /// 2026-11-25 사용 테스트 G9: 대기실 '약속 정보'·설문 화면의 코스 구성 한 줄.
  /// 후보가 나오기 전에는 방장이 고른 구성. 안 골랐으면 함께 보낼 시간에 맞춘 기본 구성
  /// ([CourseApiService.defaultSlotsFor]: 2시간 이하면 2곳, S7). 후보가 나온 뒤에는 실제로 짠 칸 순서:
  /// 확정됐으면 확정 코스(함께 고친 뒤 코스 포함)의 칸, 투표 중이면 후보를 짠 구성.
  /// '술자리'를 피한 사람이 있어 술집을 다른 칸으로 바꿨으면 그 칸에 '(술집 대신)'을 붙인다. 예: "식사 → 카페 (술집 대신)"
  static String courseLabelFor(GroupSession session) {
    final planned = session.courseSlots.isEmpty
        ? CourseApiService.defaultSlotsFor(session.toFlowData())
        : session.courseSlots;
    if (session.candidates.isEmpty) {
      return planned.map((s) => s == '카페' ? SurveyValues.cafeSlotLabel(session.cafeKind) : s).join(' → ');
    }

    // 후보를 짤 때 술집을 바꿨는지: 투표 화면 위 안내(GroupRecommendService.replaceBarSlot의 글)로 안다.
    // 바꾼 칸도 같은 함수로 다시 구한다 (술집 자리에 카페 → 활동 → 식사 중 구성에 없던 칸).
    final built = List.of(planned);
    String? substitute;
    if (session.hasBar && session.candidates.any((c) => c.notice.contains('술집'))) {
      final at = built.indexOf('술집');
      GroupRecommendService.replaceBarSlot(built, const ['술자리']);
      if (at < built.length && !planned.contains(built[at])) substitute = built[at];
    }

    final confirmed = session.confirmedCandidate;
    final slots = confirmed != null && confirmed.stops.isNotEmpty
        ? [for (final s in confirmed.stops) CourseApiService.slotOf(s.category)]
        : built;
    return slots.map((s) {
      if (s == substitute) return '$s (술집 대신)';
      if (s == '카페') return SurveyValues.cafeSlotLabel(session.cafeKind);
      return s;
    }).join(' → ');
  }

  /// 모임에서 나만 나간다. 남은 사람끼리 모임은 계속된다. (참여 중인 모임 목록의 '나가기')
  /// - 방장이 나가면 가장 먼저 들어온 다른 참여자가 방장이 된다.
  /// - 예상 인원에서 나를 빼서, 남은 사람이 다 응답하면 진행되게 한다. 내가 주인공이었으면 해제, 내 수정 요청은 취소.
  /// - 내 참여 기록·설문 응답을 지운다. 내가 마지막 한 명이면 모임도 지운다.
  /// 2026-11-24 버그 점검 L9: 모임 고치기(예상 인원 줄이기 등)와 내 기록 지우기를 한 트랜잭션으로 묶는다.
  /// (전에는 따로 저장해서, 중간에 끊기면 예상 인원만 줄고 참여 기록은 남았다.
  /// 보안 규칙은 저장 전 상태로 참여자인지 보므로, 같은 트랜잭션에서 내 참여 기록을 지워도 모임을 고칠 수 있다)
  Future<void> leaveSession(String sessionId) async {
    final user = await _timed(ensureSignedIn());
    final ref = _sessions.doc(sessionId);
    final others = (await _timed(_loadMembers(sessionId))).where((m) => m.userId != user.uid).toList()
      ..sort((a, b) => a.joinedAt.compareTo(b.joinedAt));

    await _transaction((transaction) async {
      final snapshot = await transaction.get(ref);
      final mine = await _myRecords(transaction, sessionId, user.uid);
      if (!snapshot.exists) {
        _deleteRecords(transaction, mine);
        return;
      }
      final session = GroupSession.fromDoc(snapshot);
      if (others.isEmpty) {
        // 마지막 한 명이면 모임도 지운다 (방장일 때만 지울 수 있다)
        _deleteRecords(transaction, mine);
        if (session.isHost(user.uid)) transaction.delete(ref);
        return;
      }
      transaction.update(ref, <Object, Object?>{
        'expectedCount': max(1, session.expectedCount - 1),
        if (session.isHost(user.uid)) 'hostId': others.first.userId,
        if (session.honoreeId == user.uid) 'honoreeId': null,
        if (session.activeProposalOf(user.uid) != null)
          'editProposals': [
            for (final p in session.editProposals)
              (p.byUserId == user.uid && p.isActive ? p.copyWith(status: CourseEditStatus.cancelled) : p).toMap(),
          ],
        // 2026-12-07 예약 담당: 하기로만 하고 나가면 다른 사람이 맡을 수 있게 비운다 (이미 예약한 건 남긴다)
        for (final entry in session.reservations.entries)
          if (entry.value.isMine(user.uid) && !entry.value.done) FieldPath(['reservations', entry.key]): FieldValue.delete(),
      });
      _deleteRecords(transaction, mine);
    });
  }

  /// 방장: 모임을 지운다. 모든 참여자의 목록에서 사라진다.
  /// (다른 사람의 참여 기록은 보안 규칙상 지울 수 없어서 남지만, 모임이 없으면 목록·알림에 나오지 않는다)
  Future<void> deleteSession(String sessionId) async {
    final user = await _timed(ensureSignedIn());
    final ref = _sessions.doc(sessionId);
    await _transaction((transaction) async {
      final snapshot = await transaction.get(ref);
      if (!snapshot.exists) return;
      if (!GroupSession.fromDoc(snapshot).isHost(user.uid)) throw Exception('방장만 모임을 지울 수 있어요.');
      _deleteRecords(transaction, await _myRecords(transaction, sessionId, user.uid));
      transaction.delete(ref);
    });
  }

  /// 이 모임의 내 참여 기록·설문 응답 중 있는 것 (없는 문서를 지우면 보안 규칙에서 거절되므로)
  Future<List<DocumentReference<Map<String, dynamic>>>> _myRecords(
    Transaction transaction,
    String sessionId,
    String uid,
  ) async {
    final docId = GroupMember.docId(sessionId, uid);
    final refs = [_members.doc(docId), _firestore.collection('group_preferences').doc(docId)];
    return [
      for (final ref in refs)
        if ((await transaction.get(ref)).exists) ref,
    ];
  }

  static void _deleteRecords(Transaction transaction, List<DocumentReference<Map<String, dynamic>>> refs) {
    for (final ref in refs) {
      transaction.delete(ref);
    }
  }

  Future<void> _addMember({
    required String sessionId,
    required String userId,
    required String nickname,
    required bool isHost,
    required String inviteCode,
  }) {
    final ref = _members.doc(GroupMember.docId(sessionId, userId));

    return _transaction((transaction) async {
      final existing = await transaction.get(ref);

      if (existing.exists) {
        transaction.update(ref, {'nickname': nickname.trim()});
        return;
      }

      transaction.set(ref, _newMemberFields(
        sessionId: sessionId,
        userId: userId,
        nickname: nickname,
        isHost: isHost,
        inviteCode: inviteCode,
      ));
    });
  }

  /// 새 참여 기록 문서
  /// [inviteCode]: 이 모임의 초대 코드. 규칙이 모임의 코드와 같은지 본다 (초대받은 사람만 참여, 2026-12-08 보안 점검)
  static Map<String, dynamic> _newMemberFields({
    required String sessionId,
    required String userId,
    required String nickname,
    required bool isHost,
    required String inviteCode,
  }) =>
      {
        'sessionId': sessionId,
        'inviteCode': inviteCode,
        'userId': userId,
        'nickname': nickname.trim(),
        'isHost': isHost,
        'status': 'joined',
        'isCompleted': false,
        'joinedAt': FieldValue.serverTimestamp(),
      };

  /// 헷갈리는 문자(0/O, 1/I/L)를 뺀 6자리 코드
  Future<String> _uniqueInviteCode() async {
    const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
    final random = Random.secure();

    for (var attempt = 0; attempt < 5; attempt++) {
      final code = List.generate(
        6,
        (_) => alphabet[random.nextInt(alphabet.length)],
      ).join();

      // 2026-12-08: 초대 코드 문서로 겹치는지 본다 (모임 목록은 규칙으로 막았다)
      if (await _sessionIdOfCode(code) == null && (await _legacyFindByCode(code)).isEmpty) return code;
    }

    throw Exception('초대 코드를 만들지 못했어요. 다시 시도해 주세요.');
  }

  String _formatTime(TimeOfDay time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
}
