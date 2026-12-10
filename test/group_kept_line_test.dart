// 대기실 '우리 코스'의 '모두에게 지킨 것' 한 줄 (lib/services/group_kept_line.dart, 2026-12-07).
// 실제로 지킨 것만 쓰고, 누가 무엇을 못 먹는지는 밝히지 않는다.
import 'package:course_app/models/group.dart';
import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_kept_line.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _meal = GroupPoolPlace(slot: '식사', placeId: '1', name: '한식집', categoryName: '음식점 > 한식', x: 127, y: 37.5);
const _cafe =
    GroupPoolPlace(slot: '카페', placeId: '2', name: '동네 카페', categoryName: '음식점 > 카페 > 커피전문점', x: 127, y: 37.502);

GroupStop _stop(GroupPoolPlace p) => GroupStop(
      category: p.slot,
      timeRange: '18:00 ~ 19:30',
      name: p.name,
      info: '',
      placeId: p.placeId,
      placeUrl: '',
      x: p.x,
      y: p.y,
    );

GroupConsensusState _state({
  List<GroupPoolPlace> draft = const [_meal, _cafe],
  String? budget = '1~2만원',
  Map<String, MemberTaste> tastes = const {
    'a': MemberTaste(),
    'b': MemberTaste(dietary: ['해산물']),
    // 두 사람이 같은 것을 못 먹으면 한 가지로 센다
    'c': MemberTaste(dietary: ['해산물', '견과류']),
  },
  int round = 1,
}) =>
    GroupConsensusState(
      round: round,
      order: [for (final p in draft) p.slot],
      pool: const {},
      draft: draft,
      tastes: tastes,
      rule: (hopMeters: 1000, firstMeters: 1000, meeting: (127.0, 37.5)),
      maxWalkMinutes: 15,
      budget: budget,
    );

String? _line(
  GroupConsensusState? state, {
  List<GroupPoolPlace> shown = const [_meal, _cafe],
  List<int?> walks = const [5],
  List<bool> rides = const [false],
  int limit = 15,
  int round = 1,
}) =>
    GroupKeptLine.of(
      state: state,
      round: round,
      stops: [for (final p in shown) _stop(p)],
      walkMinutes: walks,
      rides: rides,
      walkLimit: limit,
    );

void main() {
  test('지킨 것 세 가지: 가장 낮은 예산, 못 먹는 음식 몇 가지, 걷는 시간', () {
    expect(_line(_state()), '모두에게 지킨 것 · 예산 1~2만원 · 못 먹는 음식 2가지 피함 · 걸어서 15분 안');
  });

  test('누가 무엇을 못 먹는지는 쓰지 않는다 (몇 가지인지만)', () {
    final line = _line(_state())!;
    expect(line, isNot(contains('해산물')));
    expect(line, isNot(contains('견과류')));
    expect(line, isNot(contains('b')));
  });

  test('예산: 예산보다 비쌀 수 있는 곳이 있거나, 윗값이 없는 예산이면 쓰지 않는다', () {
    const pricey = GroupPoolPlace(
      slot: '식사',
      placeId: '1',
      name: '한식집',
      categoryName: '음식점 > 한식',
      x: 127,
      y: 37.5,
      verified: '평점 4.4(120) · ${CourseApiService.overBudgetLabel}',
    );
    expect(_line(_state(draft: [pricey, _cafe])), '모두에게 지킨 것 · 못 먹는 음식 2가지 피함 · 걸어서 15분 안');
    expect(_line(_state(budget: '5만원~')), '모두에게 지킨 것 · 못 먹는 음식 2가지 피함 · 걸어서 15분 안');
    expect(_line(_state(budget: null)), '모두에게 지킨 것 · 못 먹는 음식 2가지 피함 · 걸어서 15분 안');
  });

  test('못 먹는 음식: 주메뉴인 곳이나 많이 쓰는 곳(메뉴 확인 주의)이 있으면 쓰지 않는다, 아무도 없으면 쓰지 않는다', () {
    const sushi = GroupPoolPlace(slot: '식사', placeId: '1', name: '한식집', categoryName: '음식점 > 일식 > 초밥,롤', x: 127, y: 37.5);
    expect(_line(_state(draft: const [sushi, _cafe])), '모두에게 지킨 것 · 예산 1~2만원 · 걸어서 15분 안');

    const dessert =
        GroupPoolPlace(slot: '카페', placeId: '2', name: '동네 카페', categoryName: '음식점 > 카페 > 디저트카페', x: 127, y: 37.502);
    final dairy = _state(draft: const [_meal, dessert], tastes: const {'a': MemberTaste(dietary: ['유제품'])});
    expect(_line(dairy), '모두에게 지킨 것 · 예산 1~2만원 · 걸어서 15분 안');

    expect(_line(_state(tastes: const {'a': MemberTaste(), 'b': MemberTaste()})), '모두에게 지킨 것 · 예산 1~2만원 · 걸어서 15분 안');
  });

  test('걷는 시간: 넘는 구간·모르는 구간·탈것 구간이 있으면 쓰지 않는다', () {
    expect(_line(_state(), walks: const [16]), '모두에게 지킨 것 · 예산 1~2만원 · 못 먹는 음식 2가지 피함');
    expect(_line(_state(), walks: const [null]), '모두에게 지킨 것 · 예산 1~2만원 · 못 먹는 음식 2가지 피함');
    expect(_line(_state(), rides: const [true]), '모두에게 지킨 것 · 예산 1~2만원 · 못 먹는 음식 2가지 피함');
    // 장소가 하나면 걷는 구간이 없다
    expect(_line(_state(draft: const [_meal]), shown: const [_meal], walks: const [], rides: const []),
        '모두에게 지킨 것 · 예산 1~2만원 · 못 먹는 음식 2가지 피함');
  });

  test('재료가 없거나 다른 코스의 재료면 걷는 시간만, 지킨 것이 없으면 줄이 없다', () {
    expect(_line(null), '모두에게 지킨 것 · 걸어서 15분 안');
    expect(_line(_state(round: 0)), '모두에게 지킨 것 · 걸어서 15분 안');
    expect(_line(_state(), shown: const [_cafe, _meal]), '모두에게 지킨 것 · 걸어서 15분 안');
    expect(_line(null, walks: const [30]), isNull);
  });
}
