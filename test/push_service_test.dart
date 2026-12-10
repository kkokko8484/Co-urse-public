import 'package:course_app/services/push_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 푸시를 눌렀을 때 열 모임 (서버 functions/messages.js toMessage의 data.sessionId)
void main() {
  test('푸시 데이터의 모임 id', () {
    expect(PushService.sessionIdOf({'sessionId': 'abc', 'kind': 'vote'}), 'abc');
    expect(PushService.sessionIdOf({'sessionId': ''}), isNull);
    expect(PushService.sessionIdOf({}), isNull);
  });

  // 2026-12-07 내일 일정 알림 (functions/reminders.js toScheduleMessage의 data.scheduleId): 모임 대기실이 아니라 일정을 연다
  test('푸시 데이터의 일정 id', () {
    expect(PushService.scheduleIdOf({'kind': 'tomorrow', 'scheduleId': 'sch1', 'courseId': 'c1'}), 'sch1');
    expect(PushService.scheduleIdOf({'kind': 'tomorrow', 'scheduleId': ''}), isNull);
    expect(PushService.scheduleIdOf({'sessionId': 'abc', 'kind': 'vote'}), isNull);
    // 마감 알림은 모임 대기실로 (sessionId만 있다)
    expect(PushService.sessionIdOf({'sessionId': 'g1', 'kind': 'surveySoon'}), 'g1');
  });
}

