// 2026-12-10 확정 화면 시안: 의견을 합쳐 바꾼 칸을 코스 안내에 남기고, 확정 상자의 이유 띠·창과 '바뀜' 표시에 쓴다.
import 'package:course_app/models/group.dart';
import 'package:course_app/screens/group_opinion_section.dart';
import 'package:course_app/services/group_course_reasons.dart';
import 'package:flutter_test/flutter_test.dart';

const _cafe = GroupStop(category: '카페', timeRange: '14:20 ~ 15:20', name: '카페 온도', info: '', placeId: '2', placeUrl: '');
const _meal = GroupStop(category: '식사', timeRange: '13:00 ~ 14:10', name: '오늘은 파스타', info: '', placeId: '1', placeUrl: '');

GroupCandidate _c(String slotNote, {Map<String, String> reasons = const {}}) => GroupCandidate(
      id: 'A',
      title: '모두의 의견을 모은 식사·카페 코스',
      stops: const [_meal, _cafe],
      satisfaction: const {},
      score: 1,
      walkMinutes: 5,
      slotNote: slotNote,
      reasons: reasons,
    );

void main() {
  final line = GroupCourseReasons.opinionSwapLine('카페', '북카페 하루', '카페 온도');

  test('바꾼 칸 줄은 처음 장소 → 바뀐 장소로 남고, 창에서는 나에게 맞춘 점보다 먼저 나온다', () {
    expect(line, '의견으로 바꾼 곳: 카페 북카페 하루 → 카페 온도');
    expect(GroupCourseReasons.isOpinionSwapLine(line), isTrue);
    final reasons = GroupCourseReasons.reasonsOf(_c(line, reasons: const {'me': '요청한 대로 조용한 카페로 바꿨어요'}), myUserId: 'me');
    final titles = [for (final r in reasons) r.title];
    expect(titles.indexOf('의견으로 바꾼 곳'), lessThan(titles.indexOf('나에게 맞춘 점')));
    final swap = reasons.firstWhere((r) => r.title == '의견으로 바꾼 곳');
    expect(swap.text, '카페: 북카페 하루 → 카페 온도');
    expect(swap.badge, '바뀜');
    expect(swap.place, '카페 온도');
  });

  test('띠 아랫줄은 의견으로 바꾼 칸부터', () {
    const rain = '비 예보(100%)가 있어서 활동은 실내로 골랐어요. 장소 사이는 걸어가니 우산을 챙기세요';
    final preview = GroupCourseReasons.preview(GroupCourseReasons.reasonsOf(_c('$rain\n$line')));
    expect(preview.startsWith('의견 받아 카페 바꿈'), isTrue);
  });

  test('바뀐 장소 이름만 골라 확정 상자에 바뀜을 붙인다', () {
    expect(GroupConfirmedReasonBanner.changedPlaces(_c(line)), {'카페 온도'});
    expect(GroupConfirmedReasonBanner.changedPlaces(_c('')), isEmpty);
  });

  test('다른 줄은 바꾼 칸 줄로 보지 않는다', () {
    expect(GroupCourseReasons.isOpinionSwapLine('고른 활동(노래방)은 대신 A를 넣었어요'), isFalse);
  });
}
