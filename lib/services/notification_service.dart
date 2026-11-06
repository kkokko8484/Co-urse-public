import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/group.dart';
import 'firestore_service.dart';
import 'group_service.dart';

enum AppNotificationKind { group, schedule }

/// 홈 상단 종 아이콘의 알림 한 건.
class AppNotification {
  /// 같은 일에 대한 알림은 같은 id (읽음 표시에 쓴다). 예: "g:{모임id}:vote:1"
  final String id;
  final AppNotificationKind kind;

  /// 누르면 열 대상 (모임 id 또는 일정 id)
  final String targetId;
  final String title;
  final String body;

  /// 정렬 순서: 작을수록 위 (급한 것 먼저)
  final int priority;

  /// 같은 순서 안에서는 약속이 가까운 것 먼저
  final DateTime when;

  const AppNotification({
    required this.id,
    required this.kind,
    required this.targetId,
    required this.title,
    required this.body,
    required this.priority,
    required this.when,
  });
}

/// 앱 안 알림. 알림을 따로 저장하지 않고, 이미 있는 모임·일정 데이터에서 만든다.
/// (다른 사람의 알림함에 쓸 일이 없어서 보안 규칙이 단순하다. 앱을 열어야 보인다 — 푸시는 나중에)
/// 읽음 표시는 이 기기에만 저장한다.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  /// 지금 보여 줄 알림 (급한 순서)
  final ValueNotifier<List<AppNotification>> items = ValueNotifier(const []);

  /// 읽은 알림 id
  final ValueNotifier<Set<String>> readIds = ValueNotifier(const {});

  int get unreadCount => items.value.where((n) => !readIds.value.contains(n.id)).length;

  StreamSubscription<List<(GroupSession, GroupMember)>>? _groupSub;
  StreamSubscription<List<SavedScheduleRecord>>? _scheduleSub;
  StreamSubscription<User?>? _authSub;
  Timer? _ticker;
  var _groups = const <(GroupSession, GroupMember)>[];
  var _schedules = const <SavedScheduleRecord>[];

  /// 홈 화면이 처음 열릴 때 한 번 시작한다.
  void start() {
    if (_groupSub != null) return;
    _groupSub = GroupService().watchMyGroupStates().listen(
      (groups) {
        _groups = groups;
        _rebuild();
      },
      onError: (e) => debugPrint('알림: 모임 불러오기 실패 $e'),
    );
    _scheduleSub = FirestoreService().watchSchedules().listen(
      (schedules) {
        _schedules = schedules;
        _rebuild();
      },
      onError: (e) => debugPrint('알림: 일정 불러오기 실패 $e'),
    );
    // 계정이 바뀌면 그 계정의 읽음 표시를 불러온다.
    _authSub = FirebaseAuth.instance.authStateChanges().listen((_) => _loadRead());
    // '마감 1시간 전', '내일 일정'처럼 시간이 지나면 바뀌는 알림을 위해 1분마다 다시 만든다.
    _ticker = Timer.periodic(const Duration(minutes: 1), (_) => _rebuild());
  }

  /// 구독을 모두 끊는다. (다시 [start]할 수 있다)
  Future<void> stop() async {
    await _groupSub?.cancel();
    await _scheduleSub?.cancel();
    await _authSub?.cancel();
    _ticker?.cancel();
    _groupSub = null;
    _scheduleSub = null;
    _authSub = null;
    _ticker = null;
  }

  void _rebuild() {
    final now = DateTime.now();
    items.value = [
      ...fromGroups(_groups, now),
      ...fromSchedules(
        [for (final s in _schedules) (id: s.id, title: s.title, start: _startOf(s))],
        now,
      ),
    ]..sort((a, b) {
        final byPriority = a.priority.compareTo(b.priority);
        return byPriority != 0 ? byPriority : a.when.compareTo(b.when);
      });
  }

  static DateTime _startOf(SavedScheduleRecord s) {
    final parts = s.startTime.split(':');
    return DateTime(
      s.date.year,
      s.date.month,
      s.date.day,
      int.tryParse(parts.first) ?? 0,
      int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
    );
  }

  /// 알림 목록을 열면 지금 보이는 알림을 모두 읽음으로 한다.
  Future<void> markAllRead() async {
    final ids = {for (final n in items.value) n.id};
    readIds.value = ids;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_readKey(), ids.toList());
    } catch (e) {
      debugPrint('알림 읽음 저장 실패: $e');
    }
  }

  Future<void> _loadRead() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      readIds.value = (prefs.getStringList(_readKey()) ?? const []).toSet();
    } catch (_) {
      readIds.value = const {};
    }
  }

  static String _readKey() =>
      'read_notifications_${FirebaseAuth.instance.currentUser?.uid ?? 'none'}';

  // ── 알림 규칙 ──

  /// 모임 알림
  /// - 설문 중인데 내가 아직 안 했으면: 설문해 주세요
  /// - 투표 중인데 내가 아직 안 했으면: 후보가 나왔어요 (마감 1시간 안이면 마감 임박)
  /// - 확정: 코스가 확정됐어요
  /// - 취소: 모임이 취소됐어요
  static List<AppNotification> fromGroups(
    List<(GroupSession, GroupMember)> groups,
    DateTime now,
  ) {
    final result = <AppNotification>[];
    for (final (session, me) in groups) {
      final title = session.title;
      AppNotification note(String key, String head, String body, int priority) => AppNotification(
            id: 'g:${session.id}:$key',
            kind: AppNotificationKind.group,
            targetId: session.id,
            title: head,
            body: body,
            priority: priority,
            when: session.meetingStart,
          );

      switch (session.status) {
        case GroupStatus.collecting:
          if (!me.isCompleted) {
            final deadline = session.deadline;
            result.add(note(
              'survey',
              '취향 설문에 답해 주세요',
              deadline == null ? '$title · 다 모이면 코스를 추천해요' : '$title · ${_clock(deadline, now)}까지',
              2,
            ));
          }
        case GroupStatus.generating:
          break;
        case GroupStatus.voting:
          if (me.votesIn(session.round) == null) {
            final deadline = session.voteDeadline;
            final soon = deadline != null &&
                deadline.isAfter(now) &&
                deadline.difference(now) <= const Duration(hours: 1);
            result.add(soon
                ? note('vote-soon:${session.round}', '투표 마감이 얼마 안 남았어요',
                    '$title · ${_clock(deadline, now)}에 마감돼요', 0)
                : note('vote:${session.round}', '후보 코스가 나왔어요',
                    '$title · 마음에 드는 코스에 투표해 주세요', 1));
          }
        case GroupStatus.confirmed:
          final course = session.confirmedCandidate?.title;
          result.add(note(
            'confirmed',
            '코스가 확정됐어요',
            course == null || course.isEmpty ? title : '$title · $course',
            3,
          ));
        case GroupStatus.cancelled:
          result.add(note('cancelled', '모임이 취소됐어요', '$title · 마감까지 응답한 사람이 없었어요', 4));
      }
    }
    return result;
  }

  /// 일정 알림: 오늘·내일 일정 (이미 시작 시각이 지난 일정은 빼고)
  static List<AppNotification> fromSchedules(
    List<({String id, String title, DateTime start})> schedules,
    DateTime now,
  ) {
    final today = DateTime(now.year, now.month, now.day);
    final result = <AppNotification>[];
    for (final s in schedules) {
      if (!s.start.isAfter(now)) continue;
      final day = DateTime(s.start.year, s.start.month, s.start.day).difference(today).inDays;
      if (day > 1) continue;
      final time = '${s.start.hour.toString().padLeft(2, '0')}:${s.start.minute.toString().padLeft(2, '0')}';
      result.add(AppNotification(
        id: 's:${s.id}:${day == 0 ? 'today' : 'tomorrow'}',
        kind: AppNotificationKind.schedule,
        targetId: s.id,
        title: day == 0 ? '오늘 일정이 있어요' : '내일 일정이 있어요',
        body: '$time ${s.title}',
        priority: 5,
        when: s.start,
      ));
    }
    return result;
  }

  /// "오늘 18:00", "내일 09:30", "11월 20일 18:00"
  static String _clock(DateTime at, DateTime now) {
    final days = DateTime(at.year, at.month, at.day)
        .difference(DateTime(now.year, now.month, now.day))
        .inDays;
    final time = '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    return switch (days) {
      0 => '오늘 $time',
      1 => '내일 $time',
      _ => '${at.month}월 ${at.day}일 $time',
    };
  }
}
