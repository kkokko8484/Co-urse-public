// 'AI가 이렇게 짠 이유' 띠·창에 넣을 이유와 주의 (lib/services/group_course_reasons.dart, 2026-12-08 대기실 가독성 C안).
// 코스에 붙은 안내 문장을 이유·주의로 나누고, 짧은 제목·띠 미리 보기·카드 배지를 붙인다.
import 'package:course_app/models/group.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_course_reasons.dart';
import 'package:flutter_test/flutter_test.dart';

const _meal = GroupStop(
  category: '식사',
  timeRange: '13:45 ~ 14:50',
  name: '몽키스돈가스 광화문본점',
  info: '',
  placeId: '1',
  placeUrl: '',
  tasteMarks: {
    'a': ['돈가스'],
    'b': ['일식'],
    'c': [],
  },
);
const _cafe = GroupStop(category: '카페', timeRange: '15:00 ~ 16:00', name: '동네 카페', info: '', placeId: '2', placeUrl: '');
const _act = GroupStop(
  category: '활동',
  timeRange: '16:10 ~ 17:00',
  name: '레드망치 서촌점',
  info: '',
  placeId: '3',
  placeUrl: '',
  tasteMarks: {
    'a': ['소품샵'],
  },
);

const _rain = '비 예보(100%)가 있어서 활동은 실내로 골랐어요. 장소 사이는 걸어가니 우산을 챙기세요';
const _swap = '고른 활동(백화점·쇼핑몰·노래방)은 그 시간에 걸어갈 거리에서 여는 곳을 찾지 못해서, 대신 레드망치 서촌점을 넣었어요';
const _allergy = '못 먹는 음식이 있는 친구가 있어요. 알레르기 성분은 메뉴에서 직접 확인해 주세요';

GroupCandidate _c({
  List<GroupStop> stops = const [_meal, _cafe, _act],
  String notice = '',
  String slotNote = '',
  List<String> cautions = const [],
  Map<String, String> reasons = const {},
}) =>
    GroupCandidate(
      id: 'A',
      title: '우리 코스',
      stops: stops,
      satisfaction: const {},
      score: 1,
      walkMinutes: 10,
      notice: notice,
      slotNote: slotNote,
      cautions: cautions,
      reasons: reasons,
    );

void main() {
  group('이유', () {
    test('모두의 취향은 장소마다 취향 표시가 붙은 사람 수만 센다 (누구인지는 없음)', () {
      final taste = GroupCourseReasons.reasonsOf(_c()).first;
      expect(taste.kind, CourseReasonKind.taste);
      expect(taste.title, '모두의 취향');
      expect(taste.text, '모두의 설문 답을 섞어 짰어요. 식사는 2명, 활동은 1명의 취향과 맞아요');

      final none = GroupCourseReasons.reasonsOf(_c(stops: const [_cafe])).first;
      expect(none.text, '모두의 설문 답을 섞어 짰어요');
    });

    test('창의 순서: 취향 → 나에게 맞춘 점 → 날씨 → 구성 바꿈 → 지킨 것 → 대신 넣은 곳 (원래 문장 그대로)', () {
      final reasons = GroupCourseReasons.reasonsOf(
        _c(
          notice: '술자리를 피하고 싶은 친구가 있어서 술집 대신 카페로 짰어요',
          slotNote: '$_rain\n$_swap',
          reasons: const {'a': '돈가스를 좋아하는 취향에 맞춰 첫 장소로 넣었어요.', 'b': '다른 사람 이유'},
        ),
        kept: const ['예산 3~5만원', '못 먹는 음식 1가지 피함', '걸어서 10분 안'],
        myUserId: 'a',
      );
      expect([for (final r in reasons) r.title], [
        '모두의 취향',
        '나에게 맞춘 점',
        '비 예보라 실내로',
        '술집 대신 카페로',
        '모두에게 지킨 것',
        '고른 활동 대신 넣은 곳',
      ]);
      expect(reasons[1].text, '돈가스를 좋아하는 취향에 맞춰 첫 장소로 넣었어요.');
      expect(reasons[2].text, _rain);
      expect(reasons[4].text, '예산 3~5만원 · 못 먹는 음식 1가지 피함 · 걸어서 10분 안');
      expect(reasons[5].text, _swap);
      expect(reasons.any((r) => r.text == '다른 사람 이유'), isFalse, reason: '다른 사람에게 쓴 이유는 넣지 않는다');
    });

    test('날씨 한 줄의 짧은 제목', () {
      String titleOf(String line) => GroupCourseReasons.reasonsOf(_c(slotNote: line))[1].title;
      expect(titleOf(_rain), '비 예보라 실내로');
      expect(titleOf('눈 예보가 있어서 활동은 실내로 골랐어요. 장소 사이는 걸어가니 우산을 챙기세요'), '눈 예보라 실내로');
      expect(titleOf('체감 -8°로 많이 추울 것 같아서 활동은 실내로 골랐어요. 따뜻하게 입고 오세요'), '추워서 실내로');
      expect(titleOf('미세먼지가 나쁠 것 같아서 실내 활동을 찾았는데 근처에 없어 북악산을 넣었어요. 마스크를 챙기세요'),
          '미세먼지 · 실내 활동 없음');
      expect(titleOf('약속 시간에 비 예보(70%)가 있어요. 장소 사이는 걸어가니 우산을 챙기세요'), '비 예보 있음');
      expect(titleOf('약속 시간에 체감 33°로 많이 더울 것 같아요. 물을 챙기고 그늘로 다니세요'), '많이 더움');
    });

    test('빠진 칸·잠깐 들를 곳·구성 바꿈(빼고)·그 밖의 안내', () {
      final reasons = GroupCourseReasons.reasonsOf(_c(
        notice: '이번 코스는 술집은 빼고 짰어요',
        slotNote: [
          CourseApiService.missingSlotsNotice(['카페'], 15),
          CourseApiService.missingSlotsNotice(['술집'], 15, searchFailed: true),
          '활동 근처(걸어서 3분)에 사진관(인생네컷)이 있어요. 10~20분이면 들렀다 갈 수 있어요',
          '처음 보는 안내',
        ].join('\n'),
      ));
      expect([for (final r in reasons.skip(1)) r.title], ['술집은 빼고', '카페는 빼고', '술집 못 찾음', '잠깐 들를 곳', '알아 둘 것']);
    });

    test('띠 미리 보기: 코스를 바꾼 이유를 먼저 두 개까지 (지킨 것은 못 먹는 음식을 앞에)', () {
      final reasons = GroupCourseReasons.reasonsOf(
        _c(slotNote: '$_rain\n$_swap'),
        kept: const ['예산 3~5만원', '못 먹는 음식 1가지 피함'],
      );
      expect(GroupCourseReasons.preview(reasons), '비 예보라 실내로 · 대신 넣은 활동');
      expect(
        GroupCourseReasons.preview(GroupCourseReasons.reasonsOf(_c(slotNote: _rain), kept: const ['예산 3~5만원', '못 먹는 음식 1가지 피함'])),
        '비 예보라 실내로 · 못 먹는 음식 피함',
      );
      expect(GroupCourseReasons.preview(GroupCourseReasons.reasonsOf(_c(), kept: const ['걸어서 10분 안'])), '걸어서 10분 안 · 모두의 취향 반영');
      expect(GroupCourseReasons.preview(GroupCourseReasons.reasonsOf(_c())), '모두의 취향 반영');
    });
  });

  group('주의와 카드 배지', () {
    test('못 먹는 음식 주의는 먹는 곳마다 알레르기 확인, 대신 넣은 곳은 그 장소에 (주의가 먼저)', () {
      final c = _c(slotNote: _swap, cautions: const [_allergy]);
      final cautions = GroupCourseReasons.cautionsOf(c);
      expect(cautions.single.title, '알레르기 확인');
      expect(cautions.single.text, _allergy);
      final badges = GroupCourseReasons.badgesFor(c.stops, GroupCourseReasons.reasonsOf(c), cautions);
      expect(badges, [
        [(label: '알레르기 확인', warn: true)],
        [(label: '알레르기 확인', warn: true)],
        [(label: '대신 넣은 곳', warn: false)],
      ]);
    });

    test('장소 이름이 있는 주의는 그 장소에만, 오래 걷는 구간은 배지 없이 창에만', () {
      final c = _c(cautions: const [
        '해산물을(를) 못 먹는 친구가 있어요 · 몽키스돈가스 광화문본점은(는) 메뉴를 꼭 확인해 주세요',
        '시끄러운 곳을 피하고 싶은 친구가 있어요 · 레드망치 서촌점',
        '웨이팅을 피하고 싶은 친구가 있어요 · 몽키스돈가스 광화문본점은(는) 웨이팅 후기가 많아요',
        '걸어서 15분보다 오래 걸리는 구간이 있어요. 가기 전에 길을 확인해 주세요',
      ]);
      final cautions = GroupCourseReasons.cautionsOf(c);
      expect([for (final r in cautions) r.title], ['메뉴 확인', '시끄러울 수 있어요', '웨이팅이 길 수 있어요', '오래 걷는 구간']);
      final badges = GroupCourseReasons.badgesFor(c.stops, const [], cautions);
      expect(badges[0], [(label: '메뉴 확인', warn: true), (label: '웨이팅 많음', warn: true)]);
      expect(badges[1], isEmpty);
      expect(badges[2], [(label: '시끄러울 수 있음', warn: true)]);
    });
  });
}
