// 2026-12-10 웹 사용 테스트 '코스를 만들고 있어요 화면이 두 번씩 나와요'
// 만들기가 실패해 응답 받는 중으로 돌아가거나 다른 앱이 이어받을 때, 시작 시각을 새로 찍어 화면이 0%부터 다시 나왔다.
import 'package:course_app/models/group.dart';
import 'package:course_app/utils/kst.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

GroupSession _session({
  GroupStatus status = GroupStatus.collecting,
  DateTime? generatingAt,
  DateTime? generateFailedAt,
}) =>
    GroupSession(
      id: 's',
      hostId: 'a',
      title: '모임',
      status: status,
      situation: null,
      date: DateTime(2026, 12, 17),
      startTime: const TimeOfDay(hour: 18, minute: 0),
      durationHours: 4,
      meetingLocation: null,
      deadline: null,
      inviteCode: 'ABCDEF',
      generatingAt: generatingAt,
      generateFailedAt: generateFailedAt,
    );

void main() {
  final now = Kst.now();
  Duration ago(int seconds) => Duration(seconds: seconds);

  group('실패 직후 다시 만드는 중', () {
    test('방금 실패해 응답 받는 중으로 돌아왔으면 만드는 중 화면을 이어서 보여 준다', () {
      final s = _session(generatingAt: now.subtract(ago(20)), generateFailedAt: now.subtract(ago(5)));
      expect(s.retryingGenerate, isTrue);
      expect(s.keepsGeneratingStart, isTrue);
    });

    test('실패한 지 2분이 넘으면 대기실로 (오류 안내가 보이게)', () {
      final s = _session(generatingAt: now.subtract(ago(200)), generateFailedAt: now.subtract(ago(130)));
      expect(s.retryingGenerate, isFalse);
      expect(s.keepsGeneratingStart, isFalse);
    });

    test('실패한 적 없는 응답 받는 중(처음 만들기)은 새 시작 시각', () {
      final s = _session(generatingAt: null);
      expect(s.retryingGenerate, isFalse);
      expect(s.keepsGeneratingStart, isFalse);
    });

    test('응답 받는 중이 아니면 다시 만드는 중이 아니다', () {
      final s = _session(
        status: GroupStatus.voting,
        generatingAt: now.subtract(ago(20)),
        generateFailedAt: now.subtract(ago(5)),
      );
      expect(s.retryingGenerate, isFalse);
    });
  });

  group('이어받기', () {
    test('만드는 중을 이어받으면 처음 시작 시각을 그대로 쓴다', () {
      final s = _session(status: GroupStatus.generating, generatingAt: now.subtract(ago(200)));
      expect(s.keepsGeneratingStart, isTrue);
    });

    test('시작한 지 5분이 넘었으면 새로 시작한 것으로 본다 (진행 화면이 끝 단계에 멈춰 있지 않게)', () {
      final s = _session(status: GroupStatus.generating, generatingAt: now.subtract(ago(400)));
      expect(s.keepsGeneratingStart, isFalse);
    });
  });
}
