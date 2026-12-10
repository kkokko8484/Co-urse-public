import 'package:course_app/services/group_service.dart';
import 'package:flutter_test/flutter_test.dart';

bool decide(Map<String, int> approvals, {int none = 0, required int voted, required int members}) =>
    GroupService.canDecideNow(approvals: approvals, noneCount: none, voted: voted, memberCount: members);

void main() {
  group('투표: 결과가 바뀔 수 없으면 바로 확정', () {
    test('4명 중 A 3, B 1, 남은 1명 → B는 최대 2라 A 확정', () {
      expect(decide({'A': 3, 'B': 1}, voted: 3, members: 4), isTrue);
    });

    test('4명 중 A 3, B 2, 남은 1명 → B가 동점이 될 수 있어 기다림', () {
      expect(decide({'A': 3, 'B': 2}, voted: 3, members: 4), isFalse);
    });

    test('과반이 안 되면 기다림 (4명 중 A 2)', () {
      expect(decide({'A': 2, 'B': 1}, voted: 3, members: 4), isFalse);
    });

    test('2명 모임: 둘 다 고른 코스가 나와야 확정', () {
      expect(decide({'A': 1, 'C': 1}, voted: 1, members: 2), isFalse);
      expect(decide({'A': 1, 'B': 1}, voted: 2, members: 2), isFalse);
      expect(decide({'A': 2, 'B': 1}, voted: 2, members: 2), isTrue);
    });

    test('모두 투표했고 두 코스가 함께 과반이면 동점 순서로 정하러 간다', () {
      expect(decide({'A': 2, 'B': 2}, voted: 2, members: 2), isTrue);
    });

    // 2026-11-25 사용 테스트 G7: 투표 마감은 투표 시작과 약속 사이의 대략 중간 (30분~24시간), 약속 10분 전까지
    test('기본 투표 시간은 약속까지 남은 시간의 대략 절반 (30분~24시간)', () {
      final now = DateTime(2026, 11, 12, 12);
      Duration window(Duration left) => GroupService.voteWindowFor(now, now.add(left));
      expect(window(const Duration(days: 5)), const Duration(hours: 24));
      expect(window(const Duration(days: 2)), const Duration(hours: 24));
      expect(window(const Duration(hours: 10)), const Duration(hours: 5));
      expect(window(const Duration(hours: 2)), const Duration(hours: 1));
      expect(window(const Duration(minutes: 50)), const Duration(minutes: 30));
    });

    test('기본 마감은 약속 10분 전을 넘지 않는다', () {
      final now = DateTime(2026, 11, 12, 12);
      final meeting = now.add(const Duration(minutes: 35));
      expect(GroupService.defaultVoteDeadline(now, meeting), meeting.subtract(const Duration(minutes: 10)));
    });

    test('다 별로예요가 과반이면 바로 새 후보', () {
      expect(decide({}, none: 3, voted: 3, members: 5), isTrue);
      expect(decide({'A': 1}, none: 2, voted: 3, members: 5), isFalse);
    });
  });
}
