import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_course_reasons.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-10 북가좌동 목 21:00~01:00 코스: 카페 칸(22:40)이 빠지며 "카페는 빼고"만 보여
/// "걸어서 20분 안에 카페가 없다는 게 말이 되냐"는 지적. 실제로는 근처 카페가 밤 10~11시에 닫았다.
void main() {
  test('밤 10시가 넘은 칸이 빠지면 닫아서 뺐다고 말한다', () {
    final line = CourseApiService.missingSlotsNotice(['카페'], 20, lateAt: DateTime(2026, 12, 17, 22, 40));
    expect(line, '밤 10시 40분에는 근처(걸어서 20분 안) 카페가 문을 닫아서, 그 시간에 갈 만한 카페가 없어서 빼고 짰어요');
    final r = GroupCourseReasons.missingReason(line)!;
    expect(r.title, '밤늦게 닫아서 카페는 빼고');
    expect(GroupCourseReasons.preview([r]), '카페는 밤늦게 닫아서 빼고');
  });

  test('새벽도 같다', () {
    expect(
      CourseApiService.missingSlotsNotice(['카페'], 20, lateAt: DateTime(2026, 12, 18, 0, 30)),
      startsWith('밤 12시 30분에는 근처'),
    );
  });

  test('낮에 빠진 칸은 예전 문장 그대로', () {
    final line = CourseApiService.missingSlotsNotice(['카페'], 20, lateAt: DateTime(2026, 12, 17, 15, 0));
    expect(line, '근처(걸어서 20분 안)에 그 시간에 갈 만한 카페가 없어서 빼고 짰어요');
    expect(GroupCourseReasons.missingReason(line)!.title, '카페는 빼고');
  });
}
