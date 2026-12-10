// 모임 투표·수정 요청 흐름 시뮬레이션 (2026-11-26 페르소나 시험)
//
// 앱이 실제로 쓰는 판단 함수(GroupService.votingAction·votingResult·settleEditRound·mergeEdits)에
// 2~6명 페르소나가 시간에 따라 투표·요청·찬반하는 과정을 1분 단위로 흘려 보낸다.
// 숫자는 `flutter test test/group_flow_simulation_test.dart`로 보고, 테스트는 흐름이 끝나는지 같은 불변식만 확인한다.
import 'dart:math';

import 'package:course_app/models/group.dart';
import 'package:course_app/services/group_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 투표하는 사람의 성향
class Voter {
  const Voter(
    this.kind, {
    required this.threshold,
    required this.multi,
    required this.noneIfNothing,
    required this.neverP,
    required this.meanDelay,
    required this.stallAddP,
  });

  final String kind;

  /// 이 만족도 이상이면 '괜찮아요'
  final double threshold;

  /// 괜찮은 코스를 모두 고름 (false면 가장 좋은 하나만)
  final bool multi;

  /// 괜찮은 코스가 없으면 '다 별로예요' (false면 그래도 가장 나은 하나)
  final bool noneIfNothing;

  /// 이번 라운드에 끝내 투표하지 않을 확률
  final double neverP;

  /// 투표까지 평균 몇 분
  final double meanDelay;

  /// '과반이 없어요'를 보고 다음으로 나은 코스를 더 고를 확률
  final double stallAddP;
}

const easy = Voter('무난', threshold: 0.45, multi: true, noneIfNothing: false, neverP: 0.05, meanDelay: 20, stallAddP: 0.7);
const normal = Voter('보통', threshold: 0.55, multi: true, noneIfNothing: false, neverP: 0.08, meanDelay: 40, stallAddP: 0.5);
const single = Voter('하나만', threshold: 0.55, multi: false, noneIfNothing: false, neverP: 0.08, meanDelay: 30, stallAddP: 0.3);
const picky = Voter('까다로움', threshold: 0.7, multi: false, noneIfNothing: true, neverP: 0.05, meanDelay: 25, stallAddP: 0.2);
const lazy = Voter('늦음', threshold: 0.5, multi: true, noneIfNothing: false, neverP: 0.35, meanDelay: 180, stallAddP: 0.2);

/// 무작위 모임 구성 비율
const mix = [(easy, 25), (normal, 30), (single, 20), (picky, 15), (lazy, 10)];

Voter drawVoter(Random rnd) {
  var r = rnd.nextInt(100);
  for (final (v, w) in mix) {
    if (r < w) return v;
    r -= w;
  }
  return normal;
}

double expDelay(Random rnd, double mean) => -mean * log(1 - rnd.nextDouble());

final t0 = DateTime(2026, 11, 26, 12);

GroupSession votingSession({
  required int n,
  required DateTime meeting,
  required int round,
  required List<GroupCandidate> candidates,
  required DateTime? deadline,
  required bool deadlineOn,
  int? stalledRound,
  DateTime? stalledAt,
  String? honoreeId,
}) =>
    GroupSession(
      id: 's',
      hostId: 'm0',
      title: 'sim',
      status: GroupStatus.voting,
      situation: '가벼운 모임',
      date: DateTime(meeting.year, meeting.month, meeting.day),
      startTime: TimeOfDay(hour: meeting.hour, minute: meeting.minute),
      durationHours: 3,
      meetingLocation: null,
      deadline: null,
      inviteCode: '000000',
      honoreeId: honoreeId,
      expectedCount: n,
      round: round,
      voteDeadline: deadline,
      voteDeadlineEnabled: deadlineOn,
      candidates: candidates,
      voteStalledRound: stalledRound,
      voteStalledAt: stalledAt,
    );

/// 라운드마다 새 후보 세 개. 사람마다 만족도는 후보 품질 ± 개인차. '다 별로예요'로 장소를 빼고 다시 만들수록 조금씩 나빠진다.
List<GroupCandidate> makeCandidates(Random rnd, int n, int round, {double Function(int member)? bias}) {
  return [
    for (final id in ['A', 'B', 'C'])
      () {
        final quality = 0.4 + 0.4 * rnd.nextDouble() - 0.04 * (round - 1);
        final sat = {
          for (var i = 0; i < n; i++)
            'm$i': (quality + (rnd.nextDouble() - 0.5) * 0.4 + (bias?.call(i) ?? 0)).clamp(0.0, 1.0).toDouble(),
        };
        final values = sat.values;
        return GroupCandidate(
          id: id,
          title: id,
          stops: const [],
          satisfaction: sat,
          score: values.reduce((a, b) => a + b) / n + values.reduce(min),
          walkMinutes: 10,
        );
      }(),
  ];
}

List<String> choicesOf(Voter v, GroupCandidate a, GroupCandidate b, GroupCandidate c, String uid, {bool addNext = false}) {
  final ranked = [a, b, c]..sort((x, y) => y.satisfaction[uid]!.compareTo(x.satisfaction[uid]!));
  final ok = [for (final cand in ranked) if (cand.satisfaction[uid]! >= v.threshold) cand.id];
  if (ok.isEmpty) return v.noneIfNothing ? [voteNone] : [ranked.first.id];
  if (addNext) {
    // '과반이 없어요'를 보고 기준을 조금 낮춰 하나 더
    final extra = [for (final cand in ranked) if (cand.satisfaction[uid]! >= v.threshold - 0.15) cand.id];
    return v.multi ? extra : extra.take(2).toList();
  }
  return v.multi ? ok : [ok.first];
}

class VoteRun {
  VoteRun(this.rounds, this.minutes, this.how, this.winnerMin, this.submissions);
  final int rounds;
  final int minutes;
  final String how;
  final double winnerMin;
  final int submissions;
}

VoteRun simulateVote(
  Random rnd,
  List<Voter> voters, {
  required Duration lead,
  bool deadlineOn = true,
  double Function(int member)? bias,
  int maxMinutes = 60 * 24 * 7,
}) {
  final n = voters.length;
  final meeting = t0.add(lead);
  var round = 1;
  var candidates = makeCandidates(rnd, n, round, bias: bias);
  var members = [
    for (var i = 0; i < n; i++)
      GroupMember(sessionId: 's', userId: 'm$i', nickname: 'm$i', isHost: i == 0, isCompleted: true, joinedAt: t0),
  ];
  DateTime? deadline = deadlineOn ? GroupService.defaultVoteDeadline(t0, meeting) : null;
  int? stalledRound;
  DateTime? stalledAt;
  var submissions = 0;

  // 이번 라운드에 각자 투표할 시각 (null = 안 함), '과반이 없어요' 뒤 다시 고를 시각
  List<DateTime?> plan(DateTime from, {double speed = 1}) => [
        for (final v in voters)
          rnd.nextDouble() < v.neverP ? null : from.add(Duration(minutes: expDelay(rnd, v.meanDelay * speed).ceil())),
      ];
  var due = plan(t0);
  var addDue = List<DateTime?>.filled(n, null);

  GroupMember voted(GroupMember m, List<String> votes) => GroupMember(
        sessionId: m.sessionId,
        userId: m.userId,
        nickname: m.nickname,
        isHost: m.isHost,
        isCompleted: m.isCompleted,
        joinedAt: m.joinedAt,
        votes: votes,
        voteRound: round,
      );

  for (var minute = 0; minute < maxMinutes; minute++) {
    final now = t0.add(Duration(minutes: minute));
    if (!now.isBefore(meeting)) break;
    for (var i = 0; i < n; i++) {
      final uid = 'm$i';
      if (due[i] != null && !now.isBefore(due[i]!)) {
        members[i] = voted(members[i], choicesOf(voters[i], candidates[0], candidates[1], candidates[2], uid));
        due[i] = null;
        submissions++;
      }
      if (addDue[i] != null && !now.isBefore(addDue[i]!)) {
        members[i] = voted(members[i], choicesOf(voters[i], candidates[0], candidates[1], candidates[2], uid, addNext: true));
        addDue[i] = null;
        submissions++;
      }
    }
    final session = votingSession(
      n: n,
      meeting: meeting,
      round: round,
      candidates: candidates,
      deadline: deadline,
      deadlineOn: deadlineOn,
      stalledRound: stalledRound,
      stalledAt: stalledAt,
    );
    switch (GroupService.votingAction(session, members, now: now)) {
      case VotingAction.wait:
        break;
      case VotingAction.markStalled:
        stalledRound = round;
        stalledAt = now;
        addDue = [
          for (var i = 0; i < n; i++)
            members[i].votesIn(round) != null && rnd.nextDouble() < voters[i].stallAddP
                ? now.add(Duration(minutes: expDelay(rnd, 5).ceil()))
                : null,
        ];
      case VotingAction.finish:
        final result = GroupService.votingResult(session, members, now: now);
        if (result.regenerate) {
          // 새 후보 (만드는 데 1분), 투표 마감은 앱처럼: 정한 마감이 10분 넘게 남았으면 그대로, 아니면 지금부터 기본값
          round++;
          candidates = makeCandidates(rnd, n, round, bias: bias);
          stalledRound = null;
          stalledAt = null;
          final next = now.add(const Duration(minutes: 1));
          if (deadlineOn) {
            final keep = deadline != null && deadline.isAfter(next.add(const Duration(minutes: 10)));
            deadline = keep ? deadline : GroupService.defaultVoteDeadline(next, meeting);
          }
          due = plan(next, speed: 0.6);
          addDue = List<DateTime?>.filled(n, null);
          continue;
        }
        final tally = GroupService.tallyVotes(session, members);
        final allVoted = tally.voted >= session.votersAmong(members).length;
        final how = now.isAfter(voteCutoffFor(meeting))
            ? '약속 30분 전'
            : now.isAfter(GroupService.voteForcedEnd(session))
                ? '투표 마감'
                : session.voteStalled && allVoted
                    ? '과반 없음 10분'
                    : '과반';
        return VoteRun(round, minute, how, result.best.satisfaction.values.reduce(min), submissions);
    }
  }
  return VoteRun(round, maxMinutes, '안 끝남', 0, submissions);
}

String pct(int a, int b) => b == 0 ? '-' : '${(a * 100 / b).round()}%';

// ── 확정 뒤 수정 요청 ──

/// 찬반에 얼마나 잘 답하는지 (답할 확률, 평균 몇 분 뒤)
const responsiveness = {'무난': (0.8, 10.0), '보통': (0.6, 20.0), '하나만': (0.6, 20.0), '까다로움': (0.7, 15.0), '늦음': (0.25, 60.0)};

GroupStop stop(String slot, String name) =>
    GroupStop(category: slot, timeRange: '', name: name, info: slot, placeId: name, placeUrl: '', x: 127.0, y: 37.5);

final baseCourse = [stop('식사', '처음식당'), stop('카페', '처음카페'), stop('활동', '처음활동')];

/// 수정 요청 한 번의 결과
class EditStats {
  int requests = 0;
  int hostRequests = 0;
  int passed = 0; // 방장 아닌 사람 요청 중 반영됨
  int timeout = 0; // 시간이 다 돼서 빠짐 (과반 찬성도 과반 반대도 아님)
  int rejected = 0; // 반대 과반
  int conflict = 0; // 같은 칸이 먼저 바뀌어 빠짐
  int voteAsks = 0; // 사람들이 찬반을 눌러 달라고 받은 횟수 (요청 × 다른 사람)
  int voteClicks = 0; // 실제로 누른 횟수
  final waits = <int>[]; // 통과한 요청이 반영되기까지 몇 분
}

/// 지금 규칙(GroupService.settleEditRound·mergeEdits·rebaseEdit)으로 수정 요청을 흘려 본다
void simulateEditsNow(Random rnd, List<Voter> voters, EditStats stats) {
  final n = voters.length;
  var version = 0;
  var course = List.of(baseCourse);
  var proposals = <CourseEditProposal>[];
  DateTime? until;
  // 요청: 사람마다 35%가 90분 안에 칸 하나를 바꾸자고 한다
  final asks = <(int, DateTime, String)>[];
  for (var i = 0; i < n; i++) {
    if (rnd.nextDouble() < 0.35) {
      asks.add((i, t0.add(Duration(minutes: rnd.nextInt(90))), ['식사', '카페', '활동'][rnd.nextInt(3)]));
    }
  }
  // 찬반: (누가, 어떤 요청 id, 언제, 찬성?)
  final votes = <(int, String, DateTime, bool)>[];
  final createdAt = <String, DateTime>{};
  for (var minute = 0; minute < 240; minute++) {
    final now = t0.add(Duration(minutes: minute));
    var touched = false;
    for (final (i, at, slot) in asks) {
      if (at != now) continue;
      final uid = 'm$i';
      final stops = [for (final s in course) s.category == slot ? stop(slot, '$slot-$uid-$minute') : s];
      final host = i == 0;
      final id = '$uid-$minute';
      final draft = CourseEditProposal(
        id: id,
        byUserId: uid,
        byNickname: uid,
        changes: ['$slot 바꾸기'],
        title: '',
        stops: stops,
        baseVersion: version,
        baseStops: course,
        approvals: [uid],
        rejections: const [],
        status: host ? CourseEditStatus.accepted : CourseEditStatus.open,
        createdAt: now,
      );
      stats.requests++;
      if (host) stats.hostRequests++;
      createdAt[id] = now;
      proposals = [for (final p in proposals) if (p.byUserId != uid || !p.isActive) p, draft];
      // 앱처럼: 새 요청도 반대 받을 시간을 온전히 (GroupService.editRoundUntilFor)
      final fresh = now.add(GroupSession.editRoundWindow);
      if (until == null || fresh.isAfter(until)) until = fresh;
      if (!host) {
        for (var j = 0; j < n; j++) {
          if (j == i) continue;
          stats.voteAsks++;
          final (p, mean) = responsiveness[voters[j].kind]!;
          if (rnd.nextDouble() < p) {
            votes.add((j, id, now.add(Duration(minutes: expDelay(rnd, mean).ceil())), rnd.nextDouble() < 0.65));
          }
        }
      }
      touched = true;
    }
    for (final (j, id, at, approve) in votes) {
      if (at != now) continue;
      final idx = proposals.indexWhere((p) => p.id == id && p.status == CourseEditStatus.open);
      if (idx < 0) continue;
      stats.voteClicks++;
      proposals[idx] = proposals[idx].withVote('m$j', approve: approve);
      touched = true;
    }
    final timeUp = until != null && now.isAfter(until);
    if (!touched && !timeUp) continue;
    final round = GroupService.settleEditRound(proposals, n, courseVersion: version, timeUp: timeUp, hostId: 'm0');
    var result = round.proposals;
    if (round.accepted.isNotEmpty) {
      final merged = GroupService.mergeEdits(course, round.accepted, hostId: 'm0');
      result = [
        for (final p in result)
          if (round.accepted.any((a) => a.id == p.id))
            merged.conflicts.containsKey(p.id) ? p.copyWith(status: CourseEditStatus.rejected, note: '충돌') : p.copyWith(status: CourseEditStatus.applied)
          else
            p,
      ];
      if (GroupService.describeEdit(course, merged.stops).isNotEmpty) {
        course = merged.stops;
        version++;
        result = [
          for (final p in result)
            if (!p.isActive)
              p
            else
              () {
                final rebased = GroupService.rebaseEdit(p, course, version);
                if (rebased.conflict.isNotEmpty) return p.copyWith(status: CourseEditStatus.rejected, note: '충돌');
                return rebased.proposal ?? p.copyWith(status: CourseEditStatus.applied);
              }(),
        ];
      }
    }
    // 바뀐 상태를 센다
    for (final p in result) {
      final before = proposals.where((q) => q.id == p.id).firstOrNull;
      if (before == null || before.status == p.status || p.byUserId == 'm0') continue;
      if (p.status == CourseEditStatus.applied) {
        stats.passed++;
        stats.waits.add(minute - createdAt[p.id]!.difference(t0).inMinutes);
      } else if (p.status == CourseEditStatus.rejected) {
        if (p.note == '충돌') {
          stats.conflict++;
        } else if (p.rejections.length >= p.approvals.length) {
          // 반대가 찬성과 같거나 많아서 빠짐
          stats.rejected++;
        } else {
          // 반대가 적은데도 찬성이 모자라 시간이 다 돼서 빠짐 (예전 규칙)
          stats.timeout++;
        }
      }
    }
    proposals = result;
    if (round.done || !proposals.any((p) => p.isActive)) until = null;
  }
}

/// 다른 규칙이었다면 (what-if): 사람 요청이 어떻게 끝나는지만 센다 (같은 사람들, 같은 확률)
/// - 'each10': 요청마다 10분 + 과반 찬성
/// - 'lazy30': 30분 안에 반대가 찬성보다 많지 않으면 통과 (조용하면 통과), 과반 찬성이면 바로
/// - 'host30': 방장이 30분 안에 받아 주면 통과 (방장 응답 확률·시간은 방장 성향)
({int passed, int timeout, int rejected, int asks, List<int> waits}) simulateEditsWhatIf(
    Random rnd, List<Voter> voters, String rule) {
  final n = voters.length;
  var passed = 0, timeout = 0, rejected = 0, asks = 0;
  final waits = <int>[];
  for (var i = 1; i < n; i++) {
    if (rnd.nextDouble() >= 0.35) continue;
    final needed = CourseEditProposal.needed(n);
    var yes = 1, no = 0;
    final events = <(int, bool)>[];
    if (rule == 'host30') {
      asks++;
      final (p, mean) = responsiveness[voters[0].kind]!;
      if (rnd.nextDouble() < p) events.add((expDelay(rnd, mean).ceil(), rnd.nextDouble() < 0.7));
    } else {
      for (var j = 0; j < n; j++) {
        if (j == i) continue;
        asks++;
        final (p, mean) = responsiveness[voters[j].kind]!;
        if (rnd.nextDouble() < p) events.add((expDelay(rnd, mean).ceil(), rnd.nextDouble() < 0.65));
      }
    }
    events.sort((a, b) => a.$1.compareTo(b.$1));
    final window = rule == 'each10' ? 10 : 30;
    var done = false;
    for (final (at, ok) in events) {
      if (at > window) break;
      if (rule == 'host30') {
        ok ? passed++ : rejected++;
        if (ok) waits.add(at);
        done = true;
        break;
      }
      ok ? yes++ : no++;
      if (yes >= needed) {
        passed++;
        waits.add(at);
        done = true;
        break;
      }
      if (n - no < needed && rule == 'each10') {
        rejected++;
        done = true;
        break;
      }
      if (no >= needed) {
        rejected++;
        done = true;
        break;
      }
    }
    if (done) continue;
    if (rule == 'lazy30' && yes > no) {
      passed++;
      waits.add(window);
    } else if (rule == 'lazy30') {
      rejected++;
    } else {
      timeout++;
    }
  }
  return (passed: passed, timeout: timeout, rejected: rejected, asks: asks, waits: waits);
}

int percentile(List<int> sorted, double p) => sorted.isEmpty ? 0 : sorted[((sorted.length - 1) * p).round()];

void main() {
  group('투표 흐름 (페르소나 2~6명, 1분 단위)', () {
    test('무작위 모임 6,000번: 몇 라운드·몇 분 만에 어떻게 정해지나', () {
      final rnd = Random(20261126);
      final leads = [const Duration(hours: 3), const Duration(hours: 8), const Duration(hours: 26), const Duration(days: 3)];
      final lines = <String>[];
      var maxRounds = 0;
      for (var n = 2; n <= 6; n++) {
        final runs = <VoteRun>[];
        for (var k = 0; k < 1200; k++) {
          final voters = [for (var i = 0; i < n; i++) drawVoter(rnd)];
          runs.add(simulateVote(rnd, voters, lead: leads[k % leads.length], deadlineOn: k % 10 != 0));
        }
        final minutes = [for (final r in runs) r.minutes]..sort();
        final rounds = [for (final r in runs) r.rounds];
        maxRounds = max(maxRounds, rounds.reduce(max));
        final how = <String, int>{};
        for (final r in runs) {
          how[r.how] = (how[r.how] ?? 0) + 1;
        }
        lines.add('$n명 | 중앙 ${percentile(minutes, 0.5)}분 · 90% ${percentile(minutes, 0.9)}분 | '
            '새 후보 1번+ ${pct(rounds.where((r) => r >= 2).length, runs.length)} · 3번+ ${pct(rounds.where((r) => r >= 4).length, runs.length)} · 최대 ${rounds.reduce(max) - 1}번 | '
            '${how.entries.map((e) => '${e.key} ${pct(e.value, runs.length)}').join(' · ')} | '
            '확정 코스 최저 만족도 0.4 미만 ${pct(runs.where((r) => r.winnerMin < 0.4).length, runs.length)}');
        expect(runs.every((r) => r.how != '안 끝남'), isTrue, reason: '$n명: 약속 전에 정해져야 한다');
      }
      // ignore: avoid_print
      print('\n[투표 무작위]\n${lines.join('\n')}\n최대 새 후보 횟수 ${maxRounds - 1}');
    });

    test('까다로운 사람이 있는 모임: 새 후보가 몇 번까지 반복되나', () {
      final cases = <(String, List<Voter>, double Function(int))>[
        ('3명 중 2명 까다로움', [normal, picky, picky], (i) => i == 0 ? 0 : -0.1),
        ('4명: 까다로움 2 + 하나만 2', [single, single, picky, picky], (i) => i >= 2 ? -0.1 : 0),
        ('5명: 까다로움 2 + 하나만 3', [single, single, single, picky, picky], (i) => i >= 3 ? -0.1 : 0),
        ('6명: 까다로움 1 + 하나만 5', [single, single, single, single, single, picky], (i) => i == 5 ? -0.15 : 0),
      ];
      final lines = <String>[];
      for (final (name, voters, bias) in cases) {
        final rnd = Random(name.hashCode);
        for (final lead in [const Duration(hours: 8), const Duration(days: 3)]) {
          final runs = [for (var k = 0; k < 300; k++) simulateVote(rnd, voters, lead: lead, bias: bias)];
          final rounds = [for (final r in runs) r.rounds - 1]..sort();
          final subs = [for (final r in runs) r.submissions]..sort();
          lines.add('$name · 약속 ${lead.inHours}시간 전 | 새 후보 중앙 ${percentile(rounds, 0.5)}번 · 90% ${percentile(rounds, 0.9)}번 · 최대 ${rounds.last}번 | '
              '투표 제출 중앙 ${percentile(subs, 0.5)}번(모두 합쳐)');
        }
      }
      // ignore: avoid_print
      print('\n[까다로운 모임]\n${lines.join('\n')}');
    });
  });

  group('확정 뒤 수정 요청 (페르소나 2~6명, 1분 단위)', () {
    test('지금 규칙: 요청이 얼마나 통과하고, 찬반을 몇 번 눌러야 하나', () {
      final rnd = Random(1126);
      final lines = <String>[];
      for (var n = 2; n <= 6; n++) {
        final stats = EditStats();
        for (var k = 0; k < 1500; k++) {
          simulateEditsNow(rnd, [for (var i = 0; i < n; i++) drawVoter(rnd)], stats);
        }
        final others = stats.requests - stats.hostRequests;
        final waits = stats.waits..sort();
        lines.add('$n명 | 참여자 요청 $others개: 통과 ${pct(stats.passed, others)} · 반대 적은데 시간 끝나 빠짐 ${pct(stats.timeout, others)} · '
            '반대가 같거나 많아 빠짐 ${pct(stats.rejected, others)} · 충돌 ${pct(stats.conflict, others)} | '
            '찬반 부탁 ${(stats.voteAsks / 1500).toStringAsFixed(1)}번/모임 · 실제로 누름 ${pct(stats.voteClicks, stats.voteAsks)} | '
            '통과까지 중앙 ${percentile(waits, 0.5)}분');
      }
      // ignore: avoid_print
      print('\n[수정 요청: 지금 규칙]\n${lines.join('\n')}');
    });

    test('다른 규칙이었다면 (요청마다 10분 / 조용하면 통과 30분 / 방장이 받기 30분)', () {
      final lines = <String>[];
      for (final rule in ['each10', 'lazy30', 'host30']) {
        final rnd = Random(1126);
        for (var n = 2; n <= 6; n++) {
          var passed = 0, timeout = 0, rejected = 0, asks = 0, total = 0;
          final waits = <int>[];
          for (var k = 0; k < 1500; k++) {
            final r = simulateEditsWhatIf(rnd, [for (var i = 0; i < n; i++) drawVoter(rnd)], rule);
            passed += r.passed;
            timeout += r.timeout;
            rejected += r.rejected;
            asks += r.asks;
            waits.addAll(r.waits);
            total += r.passed + r.timeout + r.rejected;
          }
          waits.sort();
          lines.add('$rule $n명 | 통과 ${pct(passed, total)} · 시간 끝나 빠짐 ${pct(timeout, total)} · 반대 ${pct(rejected, total)} | '
              '찬반 부탁 ${(asks / 1500).toStringAsFixed(1)}번/모임 | 통과까지 중앙 ${percentile(waits, 0.5)}분');
        }
      }
      // ignore: avoid_print
      print('\n[수정 요청: 다른 규칙]\n${lines.join('\n')}');
    });
  });
}
