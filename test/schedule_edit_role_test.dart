import 'package:course_app/models/group.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 일정 탭 연필: 모임 일정은 방장만 모두의 코스를 고친다 (2026-12-08 B안, docs/specs/group_recommend.md '확정 뒤 고치기')
GroupSession _session({String? courseId = 'shared', String hostId = 'host'}) => GroupSession(
      id: 's',
      hostId: hostId,
      title: '모임',
      status: GroupStatus.confirmed,
      situation: null,
      date: DateTime(2026, 12, 18),
      startTime: const TimeOfDay(hour: 13, minute: 45),
      durationHours: 2,
      meetingLocation: null,
      deadline: null,
      inviteCode: 'ABCDEF',
      courseId: courseId,
      opinionFlow: true,
    );

void main() {
  ScheduleEditRole role(GroupSession? session, {String courseId = 'shared', String? userId}) =>
      ScheduleEditRole.of(session: session, scheduleCourseId: courseId, userId: userId);

  group('일정 탭 연필은 누가 쓰나', () {
    test('모임이 없으면(혼자 코스·지워진 모임) 예전처럼 내 일정만 고친다', () {
      expect(role(null, userId: 'host'), ScheduleEditRole.personal);
      expect(role(null, userId: 'friend'), ScheduleEditRole.personal);
    });

    test('방장은 모두의 코스를 고친다', () {
      expect(role(_session(), userId: 'host'), ScheduleEditRole.host);
    });

    test('친구는 고치지 않는다 (연필 대신 안내 한 줄)', () {
      expect(role(_session(), userId: 'friend'), ScheduleEditRole.friend);
    });

    test('로그인 정보를 모르면 방장으로 보지 않는다', () {
      expect(role(_session(), userId: null), ScheduleEditRole.friend);
    });

    test('방장이 바뀌면 새 방장만 고친다', () {
      final handedOver = _session(hostId: 'friend');
      expect(role(handedOver, userId: 'friend'), ScheduleEditRole.host);
      expect(role(handedOver, userId: 'host'), ScheduleEditRole.friend);
    });

    test('전에 내 일정만 고쳐 둔 일정(모임 코스가 아닌 내 코스)은 계속 내 일정만 고친다', () {
      expect(role(_session(), courseId: 'my-copy', userId: 'friend'), ScheduleEditRole.personal);
      expect(role(_session(), courseId: 'my-copy', userId: 'host'), ScheduleEditRole.personal);
    });

    test('모임에 코스 id가 없던 예전 모임은 모임 코스로 본다', () {
      expect(role(_session(courseId: null), courseId: 'anything', userId: 'host'), ScheduleEditRole.host);
      expect(role(_session(courseId: ''), courseId: 'anything', userId: 'friend'), ScheduleEditRole.friend);
    });
  });
}
