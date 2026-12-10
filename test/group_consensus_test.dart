// 모임 코스 '처음부터 1개 + 의견 한 번' 계산 (lib/services/group_consensus.dart, 2026-12-03 최종 방식 + 같은 날 새 규칙)
// 새 규칙: reports/모임 코스 규칙 바꾸기 2026-12-03.md. 실제 상황 10가지는 test/group_rules_scenarios_test.dart
import 'package:course_app/models/group.dart';
import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:flutter_test/flutter_test.dart';

// 만나는 곳 (경도, 위도). 위도 0.001도 ≈ 111m, 경도 0.001도 ≈ 88m
const _meetX = 127.0;
const _meetY = 37.5;

GroupPoolPlace _place(
  String slot,
  String name,
  String category, {
  double dx = 0,
  double dy = 0,
  int rank = 0,
  String verified = '',
}) =>
    GroupPoolPlace(
      slot: slot,
      placeId: name,
      name: name,
      categoryName: category,
      x: _meetX + dx,
      y: _meetY + dy,
      rank: rank,
      verified: verified,
    );

GroupPoolPlace _meal(String name, String food, {double dy = 0, int rank = 0, String verified = ''}) =>
    _place('식사', name, '음식점 > $food', dy: dy, rank: rank, verified: verified);

GroupPoolPlace _activity(String name, String category, {double dy = 0, int rank = 0}) =>
    _place('활동', name, category, dy: dy, rank: rank);

GroupPoolPlace _cafe(String name, {double dy = 0, int rank = 0}) =>
    _place('카페', name, '음식점 > 카페 > 커피전문점', dy: dy, rank: rank);

const TravelRule _rule = (hopMeters: 1000, firstMeters: 1000, meeting: (_meetX, _meetY));

GroupOpinion _change(String userId, String slot, GroupPoolPlace place, {int minute = 0}) => GroupOpinion(
      userId: userId,
      kind: GroupOpinion.change,
      slot: slot,
      place: place,
      at: DateTime(2026, 12, 3, 10, minute),
    );

GroupOpinion _like(String userId) =>
    GroupOpinion(userId: userId, kind: GroupOpinion.like, at: DateTime(2026, 12, 3, 10));

void main() {
  group('견주는 순서', () {
    int compare(Map<String, double> a, Map<String, double> b, {String? honoreeId, int ra = 0, int rb = 0}) =>
        GroupConsensus.compareKeys(
          GroupConsensus.mergeKey(const [], a, reflected: ra, honoreeId: honoreeId),
          GroupConsensus.mergeKey(const [], b, reflected: rb, honoreeId: honoreeId),
        );

    test('1. 0.5 미만인 사람이 적은 쪽이 평균이 낮아도 앞선다', () {
      expect(compare({'a': 0.55, 'b': 0.55}, {'a': 1.0, 'b': 0.45}), lessThan(0));
    });

    test('2. 0.5 미만 수가 같으면 가장 덜 맞는 사람이 높은 쪽', () {
      expect(compare({'a': 0.6, 'b': 0.6}, {'a': 0.9, 'b': 0.55}), lessThan(0));
    });

    test('3. 그것도 같으면 평균 (주인공 2배)', () {
      expect(compare({'a': 0.6, 'b': 0.8}, {'a': 0.6, 'b': 0.7}), lessThan(0));
      expect(compare({'a': 0.6, 'h': 0.9}, {'a': 0.9, 'h': 0.6}, honoreeId: 'h'), lessThan(0));
      expect(compare({'a': 0.6, 'h': 0.9}, {'a': 0.9, 'h': 0.6}), 0);
    });

    test('주인공은 평균에서만 2배라, 다른 사람의 최저를 낮추면서까지 앞서지 않는다', () {
      expect(compare({'a': 0.55, 'h': 1.0}, {'a': 0.6, 'h': 0.6}, honoreeId: 'h'), greaterThan(0));
    });

    test('4. 만족도가 모두 같으면 반영한 의견이 많은 쪽', () {
      expect(compare({'a': 0.6}, {'a': 0.6}, ra: 2, rb: 1), lessThan(0));
      expect(compare({'a': 0.6}, {'a': 0.6}, ra: 0, rb: 0), 0);
    });
  });

  group('코스 1개 고르기', () {
    final tastes = {
      'a': const MemberTaste(foods: ['한식']),
      'b': const MemberTaste(foods: ['한식']),
      'c': const MemberTaste(foods: ['일식']),
    };

    test('0.5 미만인 사람이 가장 적은 조합을 고른다 (다수결이 아니다)', () {
      final ranked = GroupConsensus.rankCourses(
        order: const ['식사'],
        options: {
          '식사': [
            _meal('한식집', '한식', rank: 0),
            _meal('일식집', '일식', rank: 1),
            _meal('뷔페', '뷔페', rank: 2),
          ],
        },
        tastes: tastes,
        rule: _rule,
      );
      // 한식집은 c가 0.2, 일식집은 a·b가 0.2, 뷔페는 모두 0.5 (모르는 음식)
      expect(ranked.first.stops.single.name, '뷔페');
      expect(ranked.first.satisfaction.values.every((v) => v >= 0.5), isTrue);
      expect(ranked.map((r) => r.stops.single.name), ['뷔페', '한식집', '일식집']);
    });

    test('만족도가 같으면 평점·후기 순위와 걷는 거리를 함께 본다 (순위 한 단계 = 500m)', () {
      final ranked = GroupConsensus.rankCourses(
        order: const ['식사', '카페'],
        options: {
          '식사': [_meal('한식집', '한식')],
          '카페': [
            _cafe('먼 카페', dy: 0.006, rank: 1), // 1 + 666m/500 = 2.33
            _cafe('좋은 카페', dy: 0.007, rank: 0), // 0 + 777m/500 = 1.55
            _cafe('가까운 카페', dy: 0.002, rank: 1), // 1 + 222m/500 = 1.44
          ],
        },
        tastes: tastes,
        rule: _rule,
      );
      expect([for (final r in ranked) r.stops.last.name], ['가까운 카페', '좋은 카페', '먼 카페']);

      // 거리 차이가 작으면 평점·후기가 나은 곳 (리뷰가 적은 5.0은 순위가 뒤라서 앞서지 않는다)
      final close = GroupConsensus.rankCourses(
        order: const ['식사', '카페'],
        options: {
          '식사': [_meal('한식집', '한식')],
          '카페': [_cafe('가까운 카페', dy: 0.002, rank: 1), _cafe('좋은 카페', dy: 0.003, rank: 0)],
        },
        tastes: tastes,
        rule: _rule,
      );
      expect(close.first.stops.last.name, '좋은 카페');
    });

    test('주인공은 평균에서 2배', () {
      final pair = {
        'a': const MemberTaste(foods: ['한식']),
        'h': const MemberTaste(foods: ['양식']),
      };
      final options = {
        '식사': [
          _place('식사', '한식 퓨전', '음식점 > 한식', rank: 0),
          _place('식사', '양식 퓨전', '음식점 > 양식', rank: 1),
        ],
      };
      final withoutHonoree = GroupConsensus.rankCourses(
        order: const ['식사'],
        options: options,
        tastes: pair,
        rule: _rule,
      );
      final withHonoree = GroupConsensus.rankCourses(
        order: const ['식사'],
        options: options,
        tastes: pair,
        honoreeId: 'h',
        rule: _rule,
      );
      // 둘 다 한 사람 0.2라 0.5 미만 수·최저가 같다 → 주인공이 없으면 순위, 있으면 주인공 쪽
      expect(withoutHonoree.first.stops.single.name, '한식 퓨전');
      expect(withHonoree.first.stops.single.name, '양식 퓨전');
    });

    test('주인공을 챙겨도 다른 사람이 0.5 아래로 떨어지는 코스는 고르지 않는다', () {
      final ranked = GroupConsensus.rankCourses(
        order: const ['식사'],
        options: {
          '식사': [_meal('일식집', '일식', rank: 0), _meal('뷔페', '뷔페', rank: 1)],
        },
        // 주인공 c는 일식. 일식집이면 a·b가 0.2
        tastes: tastes,
        honoreeId: 'c',
        rule: _rule,
      );
      expect(ranked.first.stops.single.name, '뷔페');
    });

    test('장소 사이가 걷는 기준을 넘는 조합과 같은 곳이 두 번 들어가는 조합은 뺀다', () {
      final shared = _place('활동', '복합공간', '여가시설 > 방탈출카페', dy: 0.001);
      final ranked = GroupConsensus.rankCourses(
        order: const ['식사', '활동', '카페'],
        options: {
          '식사': [_meal('한식집', '한식')],
          '활동': [shared, _activity('먼 방탈출', '여가시설 > 방탈출카페', dy: 0.02)],
          '카페': [_cafe('카페1', dy: 0.002), _place('카페', '복합공간', '여가시설 > 방탈출카페', dy: 0.001)],
        },
        tastes: tastes,
        rule: _rule,
      );
      expect(ranked, hasLength(1));
      expect([for (final p in ranked.single.stops) p.name], ['한식집', '복합공간', '카페1']);
    });

    test('모든 칸을 넣은 조합이 없으면 한 칸을 빼고 짠다', () {
      final ranked = GroupConsensus.rankCourses(
        order: const ['식사', '카페'],
        options: {
          '식사': [_meal('한식집', '한식')],
          '카페': [_cafe('먼 카페', dy: 0.03)],
        },
        tastes: tastes,
        rule: _rule,
      );
      expect([for (final p in ranked.first.stops) p.slot], ['식사']);
    });

    test('만나는 곳에서 1번까지 기준을 넘는 곳은 1번이 되지 않는다', () {
      final ranked = GroupConsensus.rankCourses(
        order: const ['식사'],
        options: {
          '식사': [_meal('멀지만 맞는 곳', '뷔페', dy: 0.012), _meal('가까운 한식집', '한식')],
        },
        tastes: tastes,
        rule: (hopMeters: 1000, firstMeters: 700, meeting: (_meetX, _meetY)),
      );
      expect(ranked.single.stops.single.name, '가까운 한식집');
    });

    test('1번 기준: 13분 안에 3곳 이상이면 700m, 모자라면 넓힌다', () {
      final near = [for (var i = 0; i < 3; i++) _meal('가까운 $i', '한식', dy: 0.002)];
      expect(GroupConsensus.firstLimitFor(near, (_meetX, _meetY), const [700, 1000, 1500, 2000]), 700);
      final sparse = [_meal('가까운', '한식', dy: 0.002), _meal('중간', '한식', dy: 0.008), _meal('먼', '한식', dy: 0.012)];
      expect(GroupConsensus.firstLimitFor(sparse, (_meetX, _meetY), const [700, 1000, 1500, 2000]), 1500);
    });
  });

  group('꼭 지킬 조건', () {
    final tastes = {
      'a': const MemberTaste(foods: ['일식']),
      'b': const MemberTaste(foods: ['한식'], dietary: ['해산물']),
      'c': const MemberTaste(foods: ['양식'], avoid: ['술자리'], dislikes: ['곱창']),
    };

    test('못 먹는 음식·피하는 업종·싫다고 한 음식·예산을 넘는 곳은 넣지 않는다', () {
      expect(GroupConsensus.blockedReason(_meal('초밥집', '일식 > 초밥'), tastes), '못 먹는 음식');
      expect(GroupConsensus.blockedReason(_place('술집', '이자카야', '음식점 > 술집 > 이자카야'), tastes), '피하고 싶은 곳');
      expect(GroupConsensus.blockedReason(_meal('곱창집', '한식 > 곱창,막창'), tastes), '먹기 싫은 음식');
      final pricey = _meal('비싼 한식집', '한식', verified: CourseApiService.overBudgetLabel);
      expect(GroupConsensus.blockedReason(pricey, tastes), '예산');
      expect(GroupConsensus.blockedReason(_meal('한식집', '한식'), tastes), isNull);
    });

    test('지금 칸도 예산을 넘는 곳이면 그보다 비싸지 않은 곳은 받는다', () {
      final now = _meal('지금 식당', '한식', verified: '보통 가격 · ${CourseApiService.overBudgetLabel}');
      final cheaper = _meal('덜 비싼 곳', '한식', verified: '저렴한 편 · ${CourseApiService.overBudgetLabel}');
      final dearer = _meal('더 비싼 곳', '한식', verified: '비싼 편 · ${CourseApiService.overBudgetLabel}');
      expect(GroupConsensus.blockedReason(cheaper, tastes, current: now), isNull);
      expect(GroupConsensus.blockedReason(dearer, tastes, current: now), '예산');
    });

    test('처음 코스 후보: 조건에 걸리는 곳은 빼고, 예산을 넘는 곳은 예산에 맞는 곳이 있을 때만 뺀다', () {
      final pricey = _meal('비싼 한식집', '한식', verified: CourseApiService.overBudgetLabel);
      final clean = GroupConsensus.cleanPool({
        '식사': [_meal('초밥집', '일식 > 초밥'), pricey, _meal('한식집', '한식')],
        '카페': [_cafe('카페', dy: 0.001)],
      }, tastes);
      expect(clean['식사']!.map((p) => p.name), ['한식집']);
      expect(clean['카페']!.map((p) => p.name), ['카페']);

      // 예산에 맞는 곳이 하나도 없으면 칸이 비지 않게 둔다 (2026-11-25 사용 테스트 S29)
      final onlyPricey = GroupConsensus.cleanPool({
        '식사': [pricey],
      }, tastes);
      expect(onlyPricey['식사']!.map((p) => p.name), ['비싼 한식집']);
    });
  });

  group('한 칸 바꾸기에서 보여 줄 곳', () {
    // a는 한식·방탈출, b는 양식, c는 일식. 처음 코스: 뷔페(모두 0.5) → 공원 → 카페
    final tastes = {
      'a': const MemberTaste(foods: ['한식'], activities: ['방탈출']),
      'b': const MemberTaste(foods: ['양식']),
      'c': const MemberTaste(foods: ['일식']),
    };
    final draft = [
      _meal('뷔페', '뷔페'),
      _activity('공원', '여행 > 공원', dy: 0.002),
      _cafe('카페', dy: 0.004),
    ];

    test('나에게 맞는 순 → 순위로, 걸어서 갈 만한 곳만 3곳까지 (다른 친구에게 덜 맞는 곳도 빼지 않는다)', () {
      final backups = GroupConsensus.backupsFor(
        userId: 'a',
        course: draft,
        pool: {
          '식사': [
            _meal('뷔페', '뷔페'),
            _meal('한식집', '한식', rank: 3), // a에게 가장 맞다 (b·c에게는 0.5 → 0.2지만 빼지 않는다)
            _meal('큰 뷔페', '뷔페', rank: 1),
            _meal('먼 뷔페', '뷔페', dy: 0.03, rank: 0), // 다음 장소와 너무 멀다
            _meal('뷔페2', '뷔페', rank: 2),
            _meal('뷔페3', '뷔페', rank: 4),
          ],
          '활동': [
            _activity('공원', '여행 > 공원', dy: 0.002),
            _activity('공원2', '여행 > 공원', dy: 0.002, rank: 0),
            _activity('공원3', '여행 > 공원', dy: 0.002, rank: 1),
            _activity('키이스케이프', '여가시설 > 방탈출카페', dy: 0.002, rank: 2), // a에게 가장 맞음
          ],
          '카페': [_cafe('카페'), _cafe('카페2', dy: 0.005, rank: 1)],
        },
        tastes: tastes,
        rule: _rule,
      );
      expect(backups['식사']!.map((p) => p.name), ['한식집', '큰 뷔페', '뷔페2']);
      expect(backups['활동']!.map((p) => p.name), ['키이스케이프', '공원2', '공원3']);
      expect(backups['카페']!.map((p) => p.name), ['카페2']);
    });

    test('꼭 지킬 조건에 걸리는 곳은 보여 주지 않는다', () {
      final options = GroupConsensus.rankOptions(
        userId: 'c',
        course: draft,
        index: 0,
        options: [_meal('초밥집', '일식 > 초밥'), _meal('라멘집', '일식 > 일본식라면')],
        tastes: {...tastes, 'b': const MemberTaste(foods: ['양식'], dietary: ['해산물'])},
        rule: _rule,
      );
      expect(options.map((p) => p.name), ['라멘집']);
    });

    test('미리 보기: 이동·조건·같은 곳 (다른 친구에게 덜 맞는 곳은 막지 않는다)', () {
      String? preview(GroupPoolPlace place, {Map<String, MemberTaste>? who}) => GroupConsensus.previewChange(
            course: draft,
            slot: place.slot,
            place: place,
            tastes: who ?? tastes,
            rule: _rule,
          );
      expect(preview(_meal('한식집', '한식')), isNull);
      expect(preview(_meal('먼 뷔페', '뷔페', dy: 0.03)), GroupOpinionResult.travel);
      expect(preview(_meal('뷔페', '뷔페')), GroupOpinionResult.unchanged);
      expect(preview(_meal('다른 뷔페', '뷔페')), isNull);
      final noSeafood = {...tastes, 'c': const MemberTaste(foods: ['일식'], dietary: ['해산물'])};
      expect(preview(_meal('초밥집', '일식 > 초밥'), who: noSeafood), GroupOpinionResult.blocked);
    });

    test('혼자 바꾸자고 했을 때 반영될 만한지 (모두의 만족도가 나아지거나 같으면)', () {
      bool would(GroupPoolPlace place) => GroupConsensus.wouldApply(
            course: draft,
            index: draft.indexWhere((p) => p.slot == place.slot),
            place: place,
            tastes: tastes,
          );
      // a만 0.42 → 0.69, 아무도 내려가지 않는다
      expect(would(_activity('키이스케이프', '여가시설 > 방탈출카페', dy: 0.002)), isTrue);
      // 아무의 만족도도 바뀌지 않는다 (바꾸자는 의견을 받는 쪽)
      expect(would(_cafe('카페2', dy: 0.005)), isTrue);
      // b·c가 0.5 → 0.2
      expect(would(_meal('한식집', '한식')), isFalse);
    });
  });

  group('한 번에 합치기', () {
    // a 방탈출, b 볼링, c 한식. 처음 코스: 뷔페(식사) → 공원(활동) → 카페
    final tastes = {
      'a': const MemberTaste(foods: ['한식'], activities: ['방탈출']),
      'b': const MemberTaste(foods: ['한식'], activities: ['볼링']),
      'c': const MemberTaste(foods: ['한식']),
    };
    final draft = [
      _meal('뷔페', '뷔페'),
      _activity('공원', '여행 > 공원', dy: 0.002),
      _cafe('카페', dy: 0.004),
    ];
    final escape = _activity('키이스케이프', '여가시설 > 방탈출카페', dy: 0.002);
    final bowling = _activity('볼링장', '스포츠,레저 > 볼링장', dy: 0.002);
    final koreanDraft = [_meal('한식집', '한식'), _activity('공원', '여행 > 공원', dy: 0.002), _cafe('카페', dy: 0.004)];

    test('다른 칸을 바꾼 두 의견은 함께 견줘서 둘 다 반영된다', () {
      final out = GroupConsensus.merge(
        draft: draft,
        opinions: [
          _change('a', '활동', escape),
          _change('c', '카페', _cafe('카페2', dy: 0.005)),
        ],
        tastes: tastes,
        rule: _rule,
      );
      expect([for (final p in out.course) p.name], ['뷔페', '키이스케이프', '카페2']);
      expect(out.results['a']!.outcome, GroupOpinionResult.applied);
      expect(out.results['c']!.outcome, GroupOpinionResult.applied);
      expect(out.applied, hasLength(2));
    });

    test('같은 칸에 다른 의견이면 하나만: 0.5 미만인 사람이 적어지는 쪽', () {
      final out = GroupConsensus.merge(
        draft: koreanDraft,
        opinions: [_change('a', '활동', escape, minute: 1), _change('b', '활동', bowling, minute: 2)],
        tastes: {
          'a': const MemberTaste(foods: ['한식'], activities: ['방탈출']), // 0.73
          'b': const MemberTaste(foods: ['일식'], activities: ['볼링']), // 0.24, 볼링이면 0.51
          'c': const MemberTaste(foods: ['한식']), // 1
        },
        rule: _rule,
      );
      expect(out.results['b']!.outcome, GroupOpinionResult.applied);
      expect(out.results['a']!.outcome, GroupOpinionResult.conflict);
      expect(out.course[1].name, '볼링장');
    });

    test('먼저 낸 순서는 보지 않는다: 의견 순서·시각을 바꿔도 결과가 같다', () {
      // a와 b는 서로 같은 처지 (만족도·순위·거리가 모두 같다)
      final even = {
        'a': const MemberTaste(foods: ['한식'], activities: ['방탈출']),
        'b': const MemberTaste(foods: ['한식'], activities: ['볼링']),
        'c': const MemberTaste(foods: ['일식']),
      };
      final first = GroupConsensus.merge(
        draft: koreanDraft,
        opinions: [_change('a', '활동', escape, minute: 1), _change('b', '활동', bowling, minute: 2)],
        tastes: even,
        rule: _rule,
      );
      final swapped = GroupConsensus.merge(
        draft: koreanDraft,
        opinions: [_change('b', '활동', bowling, minute: 1), _change('a', '활동', escape, minute: 2)],
        tastes: even,
        rule: _rule,
      );
      expect(swapped.results['a']!.outcome, first.results['a']!.outcome);
      expect(swapped.results['b']!.outcome, first.results['b']!.outcome);
      expect([for (final p in swapped.course) p.name], [for (final p in first.course) p.name]);
      expect(first.applied, hasLength(1));
    });

    test('주인공의 의견은 0.5 미만 수·최저가 같을 때 평균에서 2배라 앞선다', () {
      final even = {
        'a': const MemberTaste(foods: ['한식'], activities: ['방탈출']),
        'b': const MemberTaste(foods: ['한식'], activities: ['볼링']),
        'c': const MemberTaste(foods: ['일식']),
      };
      for (final honoree in ['a', 'b']) {
        final out = GroupConsensus.merge(
          draft: koreanDraft,
          opinions: [_change('a', '활동', escape, minute: 1), _change('b', '활동', bowling, minute: 2)],
          tastes: even,
          honoreeId: honoree,
          rule: _rule,
        );
        expect(out.results[honoree]!.outcome, GroupOpinionResult.applied, reason: '주인공 $honoree');
        expect(out.results[honoree == 'a' ? 'b' : 'a']!.outcome, GroupOpinionResult.conflict);
      }
    });

    test('같은 곳으로 바꾸자고 한 사람끼리는 하나로 묶어 함께 반영된다', () {
      final out = GroupConsensus.merge(
        draft: draft,
        opinions: [_change('a', '활동', escape), _change('b', '활동', escape, minute: 1)],
        tastes: tastes,
        rule: _rule,
      );
      expect(out.results['a']!.outcome, GroupOpinionResult.applied);
      expect(out.results['b']!.outcome, GroupOpinionResult.applied);
      expect(out.applied.single.by, ['a', 'b']);
    });

    test('모두의 만족도가 나빠지는 바꾸기는 반영하지 않고, 나아지거나 같은 바꾸기는 받는다', () {
      // a가 일식집으로 바꾸면 b·c가 0.5 → 0.2 (0.5 미만 수는 같고 최저가 낮아진다)
      final worse = GroupConsensus.merge(
        draft: draft,
        opinions: [_change('a', '식사', _meal('일식집', '일식'))],
        tastes: tastes,
        rule: _rule,
      );
      expect(worse.results['a']!.outcome, GroupOpinionResult.notBetter);
      expect(worse.course, draft);

      // 카페를 바꿔도 아무의 만족도도 바뀌지 않는다 → 바꾸자는 의견을 받는다
      final cafe = GroupConsensus.merge(
        draft: draft,
        opinions: [_change('c', '카페', _cafe('카페2', dy: 0.005)), _like('b')],
        tastes: tastes,
        rule: _rule,
      );
      expect(cafe.results['c']!.outcome, GroupOpinionResult.applied);

      // 한식집으로 바꾸면 모두 한식이라 오른다
      final better = GroupConsensus.merge(
        draft: draft,
        opinions: [_change('c', '식사', _meal('한식집', '한식')), _like('b')],
        tastes: tastes,
        rule: _rule,
      );
      expect(better.results['c']!.outcome, GroupOpinionResult.applied);
    });

    test('좋아요를 누른 사람 몫으로 칸을 지키지 않는다: 모두에게 더 나으면 바꾼다', () {
      // b(한식)는 좋아요. a·c(일식)가 일식집으로 바꾸자고 하면 0.5 미만이 2명 → 1명
      final out = GroupConsensus.merge(
        draft: koreanDraft,
        opinions: [_change('a', '식사', _meal('일식집', '일식')), _like('b')],
        tastes: {
          'a': const MemberTaste(foods: ['일식']),
          'b': const MemberTaste(foods: ['한식']),
          'c': const MemberTaste(foods: ['일식']),
        },
        rule: _rule,
      );
      expect(out.results['a']!.outcome, GroupOpinionResult.applied);
      expect(out.course.first.name, '일식집');
    });

    test('누가 0.5 아래라는 이유만으로 막지 않는다: 0.5 미만이 줄면 받는다', () {
      // 셋 다 0.42 (0.5 미만 3명). a가 일식집으로 바꾸면 a·b는 0.73, c는 0.24 → 0.5 미만 1명
      final out = GroupConsensus.merge(
        draft: draft,
        opinions: [_change('a', '식사', _meal('일식집', '일식'))],
        tastes: {
          'a': const MemberTaste(foods: ['일식'], activities: ['방탈출']),
          'b': const MemberTaste(foods: ['일식'], activities: ['볼링']),
          'c': const MemberTaste(foods: ['양식'], activities: ['방탈출']),
        },
        rule: _rule,
      );
      expect(out.results['a']!.outcome, GroupOpinionResult.applied);
    });

    test('꼭 지킬 조건에 걸리는 곳은 합치지 않는다 (못 먹는 음식·예산)', () {
      final out = GroupConsensus.merge(
        draft: draft,
        opinions: [
          _change('a', '식사', _meal('초밥집', '일식 > 초밥')),
          _change('b', '카페', _place('카페', '비싼 카페', '음식점 > 카페', dy: 0.005, verified: CourseApiService.overBudgetLabel)),
        ],
        tastes: {...tastes, 'c': const MemberTaste(foods: ['한식'], dietary: ['해산물'])},
        rule: _rule,
      );
      expect(out.results['a']!.outcome, GroupOpinionResult.blocked);
      expect(out.results['b']!.outcome, GroupOpinionResult.blocked);
      expect(out.course, draft);
    });

    test('앞뒤 장소와 너무 먼 곳은 이동으로 빠진다', () {
      final out = GroupConsensus.merge(
        draft: draft,
        opinions: [_change('c', '카페', _cafe('먼 카페', dy: 0.02))],
        tastes: tastes,
        rule: _rule,
      );
      expect(out.results['c']!.outcome, GroupOpinionResult.travel);
      expect(out.course, draft);
    });

    test('이웃한 두 칸이 함께 바뀌어 멀어지면 모두에게 더 나은 쪽만, 다른 쪽은 이동으로 빠진다', () {
      // 활동을 남쪽 끝, 카페를 북쪽 끝으로: 하나씩은 괜찮지만 둘이 함께면 둘 사이가 기준(85%)을 넘는다
      final out = GroupConsensus.merge(
        draft: draft,
        opinions: [
          _change('a', '활동', _activity('키이스케이프', '여가시설 > 방탈출카페', dy: -0.003)),
          _change('c', '카페', _cafe('북쪽 카페', dy: 0.009), minute: 1),
        ],
        tastes: tastes,
        rule: _rule,
      );
      // a의 바꾸기는 0.5 미만을 2명 → 1명으로 줄이고, c의 카페는 만족도를 바꾸지 않는다
      expect(out.results['a']!.outcome, GroupOpinionResult.applied);
      expect(out.results['c']!.outcome, GroupOpinionResult.travel);
    });

    test('실제 길로 넘은 조합은 건너뛰고 다음으로 나은 조합, 여러 번 넘으면 처음 코스', () {
      final opinions = [_change('a', '활동', escape), _change('c', '카페', _cafe('카페2', dy: 0.005))];
      final best = GroupConsensus.merge(draft: draft, opinions: opinions, tastes: tastes, rule: _rule);
      expect(best.applied, hasLength(2));

      final next = GroupConsensus.merge(
        draft: draft,
        opinions: opinions,
        tastes: tastes,
        rule: _rule,
        rejected: {best.signature},
      );
      expect([for (final p in next.course) p.name], ['뷔페', '키이스케이프', '카페']);
      expect(next.results['a']!.outcome, GroupOpinionResult.applied);
      expect(next.results['c']!.outcome, GroupOpinionResult.travel);

      final kept = GroupConsensus.merge(
        draft: draft,
        opinions: opinions,
        tastes: tastes,
        rule: _rule,
        rejected: {best.signature, next.signature},
        keepDraft: true,
      );
      expect(kept.course, draft);
      expect(kept.applied, isEmpty);
      expect(kept.results.values.map((r) => r.outcome), everyElement(GroupOpinionResult.travel));
    });

    test('코스에 없는 칸·이미 코스에 있는 곳은 바꿀 것이 없다', () {
      final out = GroupConsensus.merge(
        draft: draft,
        opinions: [
          _change('a', '술집', _place('술집', '이자카야', '음식점 > 술집 > 일본식주점')),
          _change('b', '카페', _cafe('카페', dy: 0.004)),
        ],
        tastes: tastes,
        rule: _rule,
      );
      expect(out.results['a']!.outcome, GroupOpinionResult.unchanged);
      expect(out.results['b']!.outcome, GroupOpinionResult.unchanged);
      expect(out.course, draft);
    });

    test('바꾸자는 의견이 없으면 처음 코스 그대로', () {
      final out = GroupConsensus.merge(
        draft: draft,
        opinions: [_like('a'), _like('b')],
        tastes: tastes,
        rule: _rule,
      );
      expect(out.course, draft);
      expect(out.applied, isEmpty);
      expect(out.results, isEmpty);
    });

    test('반영한 바꾸기를 뒤에서부터 빼고 다시 만들 수 있다', () {
      final cafe2 = _cafe('카페2', dy: 0.005);
      final applied = <AppliedChange>[
        (slot: '활동', place: escape, by: ['a']),
        (slot: '카페', place: cafe2, by: ['c']),
      ];
      expect([for (final p in GroupConsensus.applyChanges(draft, applied)) p.name], ['뷔페', '키이스케이프', '카페2']);
      expect([for (final p in GroupConsensus.applyChanges(draft, applied.sublist(0, 1))) p.name],
          ['뷔페', '키이스케이프', '카페']);
    });
  });

  group('취향 표시', () {
    test('식사는 고른 음식, 활동은 고른 활동을 표시한다 (없으면 빈 목록)', () {
      const taste = MemberTaste(foods: ['일식', '한식'], activities: ['방탈출']);
      expect(GroupConsensus.tasteMarks(taste, _meal('스시집', '일식 > 초밥')), ['일식']);
      expect(GroupConsensus.tasteMarks(taste, _meal('뷔페', '뷔페')), isEmpty);
      expect(GroupConsensus.tasteMarks(taste, _activity('키이스케이프', '여가시설 > 방탈출카페')), ['방탈출']);
      expect(GroupConsensus.tasteMarks(taste, _activity('공원', '여행 > 공원')), isEmpty);
      expect(GroupConsensus.tasteMarks(const MemberTaste(foods: ['아시아']), _meal('쌀국수', '아시아음식 > 베트남음식')), ['아시아']);
    });

    test('한 곳에 여러 사람이 표시될 수 있다 (그 칸의 주인이라는 뜻이 아니다)', () {
      final marks = GroupConsensus.marksFor(
        [_meal('한식집', '한식'), _cafe('카페', dy: 0.002)],
        {
          'a': const MemberTaste(foods: ['한식']),
          'b': const MemberTaste(foods: ['한식', '일식']),
          'c': const MemberTaste(foods: ['일식']),
        },
      );
      expect(marks[0], {
        'a': ['한식'],
        'b': ['한식'],
      });
      expect(marks[1], isEmpty);
    });

    test('표시는 모임 문서에 저장했다 읽어도 같다', () {
      const stop = GroupStop(
        category: '식사',
        timeRange: '18:00 ~ 19:30',
        name: '한식집',
        info: '한식 · 서울',
        placeId: 'p1',
        placeUrl: '',
        tasteMarks: {
          'a': ['한식'],
          'b': ['한식', '단체석'],
        },
      );
      final back = GroupStop.fromMap(stop.toMap());
      expect(back.tasteMarks, stop.tasteMarks);
      expect(back.withTime('19:00 ~ 20:30').tasteMarks, stop.tasteMarks);
      expect(GroupStop.fromMap(stop.withTasteMarks(const {}).toMap()).tasteMarks, isEmpty);
    });
  });

  group('저장', () {
    test('취향·장소·의견을 저장했다 읽으면 같다', () {
      const taste = MemberTaste(
        foods: ['한식'],
        conditions: ['식사:단체석'],
        activities: ['방탈출'],
        avoid: ['시끄러운 곳'],
        dietary: ['갑각류'],
        dislikes: ['회'],
      );
      final back = GroupConsensus.tasteFromMap(GroupConsensus.tasteToMap(taste));
      expect(back.foods, taste.foods);
      expect(back.conditions, taste.conditions);
      expect(back.activities, taste.activities);
      expect(back.avoid, taste.avoid);
      expect(back.dietary, taste.dietary);
      expect(back.dislikes, taste.dislikes);

      final place = _meal('한식집', '한식', rank: 2);
      final again = GroupPoolPlace.fromMap(place.toMap());
      expect(again.name, '한식집');
      expect(again.rank, 2);
      expect(again.x, place.x);

      final opinion = _change('a', '식사', place, minute: 5);
      final read = GroupOpinion.fromMap('a', opinion.toMap())!;
      expect(read.isChange, isTrue);
      expect(read.slot, '식사');
      expect(read.place!.name, '한식집');
      expect(read.at, opinion.at);
      expect(GroupOpinion.fromMap('a', {'kind': '??'}), isNull);
    });

    test('결과 문장', () {
      const applied = GroupOpinionResult(userId: 'a', slot: '활동', from: '공원', to: '방탈출 카페', outcome: 'applied');
      expect(applied.message, '활동은 방탈출 카페로 바꿨어요');
      const notBetter = GroupOpinionResult(userId: 'a', slot: '식사', from: '뷔페', to: '일식집', outcome: 'notBetter');
      expect(notBetter.message, '모두의 만족도를 견줘 보니 지금 뷔페는 그대로 두는 게 더 나았어요');
      // 예전 '손해' 결과로 저장된 모임도 같은 문장으로 읽는다
      const harm = GroupOpinionResult(userId: 'a', slot: '식사', from: '뷔페', to: '일식집', outcome: 'harm');
      expect(harm.message, notBetter.message);
      const blocked = GroupOpinionResult(userId: 'a', slot: '식사', from: '뷔페', to: '초밥집', outcome: 'blocked');
      expect(blocked.message, '초밥집은 모두가 지키기로 한 조건(못 먹는 음식·예산 등)에 걸려서 그대로 뒀어요');
    });
  });
}
