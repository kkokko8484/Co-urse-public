// 2026-12-08 광화문 모임(실제 방, 10분 걷기·식사→활동) 점검에서 고친 세 가지.
// 두 사람 모두 족발·보쌈·돈가스·노래방을 골랐고, 한 사람은 '시끄러운 곳'도 피했다.
// 고치기 전: 1번 반경 400m에 족발집(445m)이 빠져 돈가스집만 남고, 노래방은 그 사람 0.37로 밀려
// 아무도 안 고른 소품 가게(레드망치)가 들어갔다. 안내는 '여는 곳을 찾지 못해서'라고 사실과 다르게 말했다.
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter_test/flutter_test.dart';

GroupPoolPlace _p(String slot, String name, String cat, double x, double y, int rank) =>
    GroupPoolPlace(slot: slot, placeId: name, name: name, categoryName: cat, x: x, y: y, rank: rank);

void main() {
  const meeting = (126.97685309595215, 37.57596445980707);
  final tastes = {
    'host': const MemberTaste(
      foods: ['피자', '파스타', '버거', '초밥·회', '돈가스', '덮밥·우동', '국물요리', '고기구이', '생선·해물', '백반·한정식', '족발·보쌈'],
      activities: ['팝업', '문구·굿즈', '백화점·쇼핑몰', '노래방', '보드게임', '운동'],
      conditions: ['식사:왁자지껄', '매장 안 화장실'],
    ),
    'friend': const MemberTaste(
      foods: ['족발·보쌈', '파스타', '돈가스'],
      activities: ['백화점·쇼핑몰', '노래방', '강아지카페'],
      conditions: ['식사:단체석', '매장 안 화장실'],
      avoid: ['시끄러운 곳'],
    ),
  };
  final meals = [
    _p('식사', '조선부뚜막족발보쌈 서촌점', '음식점 > 한식 > 육류,고기 > 족발,보쌈', 126.971865081013, 37.5765733496185, 0),
    _p('식사', '스미스가 좋아하는 한옥', '음식점 > 양식 > 이탈리안', 126.98006415817424, 37.578014807861855, 1),
    _p('식사', '비비돈가스', '음식점 > 일식 > 돈까스,우동', 126.979080388709, 37.5739547564638, 4),
    _p('식사', '몽키스돈가스 광화문본점', '음식점 > 일식 > 돈까스,우동', 126.973596736546, 37.5744600164172, 5),
  ];
  final acts = [
    _p('활동', '레드망치 서촌점', '가정,생활 > 생활용품점 > 인테리어장식판매', 126.973463857373, 37.5788694530835, 0),
    _p('활동', '베르사유', '가정,생활 > 여가시설 > 노래방', 126.972867017326, 37.5763825733521, 1),
  ];

  test('직접 고른 노래방은 그 사람이 시끄러운 곳을 피했어도 깎지 않는다', () {
    final stop = GroupConsensus.stopOf(acts[1]);
    final sat = GroupRecommendService.memberSatisfaction(tastes['friend']!, [stop], walkMinutes: 0);
    expect(sat, greaterThanOrEqualTo(0.9));
    // 노래방을 고르지 않은 사람이 시끄러운 곳을 피하면 그대로 깎는다
    const other = MemberTaste(activities: ['전시'], avoid: ['시끄러운 곳']);
    expect(GroupRecommendService.memberSatisfaction(other, [stop], walkMinutes: 0), lessThan(0.3));
  });

  test('주의 문구: 피한 사람이 모두 직접 고른 활동이면 알리지 않는다', () {
    final place = KakaoPlace(id: '1', name: '베르사유', categoryName: '가정,생활 > 여가시설 > 노래방', addressName: '', roadAddressName: '', phone: '', placeUrl: '', x: 0, y: 0, distance: 0);
    expect(GroupRecommendService.cautionsFor([('활동', place, '')], tastes.values.toList()), isEmpty);
    const other = MemberTaste(activities: ['전시'], avoid: ['시끄러운 곳']);
    expect(GroupRecommendService.cautionsFor([('활동', place, '')], [other]), isNotEmpty);
  });

  test('1번 반경: 걷는 시간 안까지 넓혀서 두 사람이 고른 족발집 → 노래방', () {
    final result = GroupConsensus.rankWithFirstRadius(
      order: const ['식사', '활동'],
      options: {'식사': meals, '활동': acts},
      tastes: tastes,
      hopMeters: 500,
      meeting: meeting,
      firstRadii: CourseApiService.firstRadiiFor(10),
    );
    expect(result.rule.firstMeters, 500);
    expect(result.ranked.first.stops.map((p) => p.name), ['조선부뚜막족발보쌈 서촌점', '베르사유']);
  });

  test('넓혀도 확실히 낫지 않으면 처음 반경 그대로', () {
    // 반경 안에 이미 맞는 곳이 있으면 400m 그대로
    final result = GroupConsensus.rankWithFirstRadius(
      order: const ['식사', '활동'],
      options: {
        '식사': [
          _p('식사', '가까운 족발', '음식점 > 한식 > 육류,고기 > 족발,보쌈', 126.9760, 37.5760, 0),
          ...meals,
        ],
        '활동': acts,
      },
      tastes: tastes,
      hopMeters: 500,
      meeting: meeting,
      firstRadii: CourseApiService.firstRadiiFor(10),
    );
    expect(result.rule.firstMeters, 400);
    expect(result.ranked.first.stops.first.name, '가까운 족발');
  });

  group('활동 안내 문구는 실제 이유를 말한다', () {
    final course = [meals[3], acts[0]];
    test('맞는 곳이 후보에 있었으면 "찾지 못해서"라고 하지 않는다', () {
      final note = GroupRecommendService.unmatchedActivityNotice(course, tastes, options: acts);
      expect(note, isNot(contains('찾지 못해서')));
      expect(note, contains('베르사유'));
      expect(note, contains('레드망치 서촌점'));
    });
    test('맞는 곳이 모두 누군가 피하고 싶은 것에 걸리면 그렇게 말한다', () {
      final avoidTastes = {
        ...tastes,
        'third': const MemberTaste(activities: ['전시'], avoid: ['시끄러운 곳']),
      };
      final note = GroupRecommendService.unmatchedActivityNotice(course, avoidTastes, options: acts);
      expect(note, contains('피하고 싶은 것'));
    });
    test('후보에 없었으면 예전처럼 찾지 못했다고 한다', () {
      final note = GroupRecommendService.unmatchedActivityNotice(course, tastes, options: [acts[0]]);
      expect(note, contains('찾지 못해서'));
    });
  });
}
