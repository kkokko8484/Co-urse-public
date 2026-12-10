import 'package:course_app/models/group.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:flutter_test/flutter_test.dart';

SatisfactionStop _stop(String slot, String category,
        {String name = '가게', int? price, bool busy = false, String verified = ''}) =>
    (slot: slot, category: category, name: name, price: price, busy: busy, verified: verified);

double _score(MemberTaste taste, List<SatisfactionStop> stops, {int walk = 10}) =>
    GroupRecommendService.memberSatisfaction(taste, stops, walkMinutes: walk);

void main() {
  final vietnamese = _stop('식사', '음식점 > 아시아음식 > 동남아음식 > 베트남음식');
  final museum = _stop('활동', '문화,예술 > 미술관');
  final cinema = _stop('활동', '문화,예술 > 영화,영상 > 영화관');

  group('모임 만족도: 취향 전체로 계산', () {
    test('답한 항목이 없으면 0.6', () {
      expect(_score(const MemberTaste(), [vietnamese]), 0.6);
    });

    test('음식: 고른 음식이면 1, 다른 음식이 확실하면 0.2, 모르면 0.5', () {
      expect(_score(const MemberTaste(foods: ['아시아']), [vietnamese]), 1.0);
      expect(_score(const MemberTaste(foods: ['한식']), [vietnamese]), closeTo(0.2, 1e-9));
      expect(_score(const MemberTaste(foods: ['한식']), [_stop('식사', '음식점 > 뷔페')]), 0.5);
    });

    // 2026-12-08 사용자 요청: 음식 1·2·3순위 + 세부 종류
    test('음식 순위: 1순위 1 · 2순위 0.85 · 3순위 0.7, 세부만 고른 갈래의 다른 종류는 0.3', () {
      const ranked = MemberTaste(foods: ['국물요리', '일식', '중식']);
      final soup = _stop('식사', '음식점 > 한식 > 해장국', name: '청진옥');
      final sushi = _stop('식사', '음식점 > 일식 > 초밥,롤', name: '스시이도');
      final chinese = _stop('식사', '음식점 > 중식 > 중국요리', name: '진진');
      final mackerel = _stop('식사', '음식점 > 한식 > 해물,생선', name: '고등어 정식');
      expect(_score(ranked, [soup]), 1.0);
      expect(_score(ranked, [sushi]), closeTo(0.85, 1e-9));
      expect(_score(ranked, [chinese]), closeTo(0.7, 1e-9));
      // 국물요리를 골랐는데 고등어구이집: 같은 한식이라도 맞음이 아니다
      expect(_score(ranked, [mackerel]), closeTo(0.3, 1e-9));
      // 한식 아무거나를 골랐으면 고등어구이집도 맞음
      expect(_score(const MemberTaste(foods: ['한식']), [mackerel]), 1.0);
      // 직접 적은 음식만 있으면 그것이 1순위
      expect(_score(const MemberTaste(foods: ['쌀국수집']), [_stop('식사', '음식점 > 아시아음식', name: '하노이 쌀국수집')]), 1.0);
    });

    test('이유 줄: 2순위가 맞으면 몇 순위인지, 같은 갈래의 다른 종류면 비슷함', () {
      const ranked = MemberTaste(foods: ['국물요리', '일식']);
      expect(GroupRecommendService.fitDetail(ranked, [_stop('식사', '음식점 > 한식 > 해장국', name: '청진옥')]), '음식 맞음');
      expect(GroupRecommendService.fitDetail(ranked, [_stop('식사', '음식점 > 일식 > 초밥,롤', name: '스시이도')]), '음식 맞음(2순위)');
      expect(
        GroupRecommendService.fitDetail(ranked, [_stop('식사', '음식점 > 한식 > 해물,생선', name: '고등어 정식')]),
        '음식 비슷함(원하는 것 한식(국물요리)·일식)',
      );
      expect(
        GroupRecommendService.fitDetail(ranked, [_stop('식사', '음식점 > 양식 > 피자', name: '피자집')]),
        '음식 안 맞음(원하는 것 한식(국물요리)·일식)',
      );
    });

    test('활동까지 보면 음식이 같아도 점수가 갈린다', () {
      const likesExhibit = MemberTaste(foods: ['아시아'], activities: ['전시']);
      final withMuseum = _score(likesExhibit, [vietnamese, museum]);
      final withCinema = _score(likesExhibit, [vietnamese, cinema]);
      expect(withMuseum, 1.0);
      // 음식 1.0(0.4) + 활동 0.3(0.25) → 0.475 / 0.65
      expect(withCinema, closeTo(0.475 / 0.65, 1e-9));
    });

    // 2026-12-03 설문 바꾸기 3단계: 분위기 대신 칸별 자리 조건
    test('자리 조건: 업종으로 보는 조건은 업종으로, 후기로 보는 조건은 확인한 정보의 근거로', () {
      const quietBar = MemberTaste(conditions: ['술집:조용한 바']);
      expect(_score(quietBar, [_stop('술집', '음식점 > 술집 > 와인바')]), 1.0);
      expect(_score(quietBar, [_stop('술집', '음식점 > 술집 > 호프,요리주점')]), closeTo(0.2, 1e-9));

      // 식사 단체석: 있다는 후기 1, 없다는 후기 0.2, 근거 없음 0.5
      const group = MemberTaste(conditions: ['식사:단체석']);
      expect(_score(group, [_stop('식사', '음식점 > 한식', verified: '평점 4.3(120) · 단체석 있다는 후기 "…단체석 완비…"')]), 1.0);
      expect(_score(group, [_stop('식사', '음식점 > 한식', verified: '단체석 없다는 후기 "…단체석은 없어요…"')]), closeTo(0.2, 1e-9));
      expect(_score(group, [_stop('식사', '음식점 > 한식', verified: '평점 4.3(120)')]), 0.5);
      // 코스에 그 칸이 없으면 점수에 넣지 않는다 (답한 항목이 없는 것과 같다)
      expect(_score(group, [_stop('카페', '음식점 > 카페')]), 0.6);

      // 공통 조건(주차)은 식사·카페·술집 칸의 평균. 활동은 보지 않는다
      const parking = MemberTaste(conditions: ['주차']);
      expect(
        _score(parking, [
          _stop('식사', '음식점 > 한식', verified: '주차 된다는 후기 "…주차 가능…"'),
          _stop('카페', '음식점 > 카페', verified: '주차 안 된다는 후기 "…주차 불가…"'),
          _stop('활동', '문화,예술 > 미술관'),
        ]),
        closeTo(0.6, 1e-9),
      );
    });

    test('자리 조건 설명: 조건마다 맞음·안 맞음·모름 (모름은 후기가 없다는 뜻)', () {
      const taste = MemberTaste(conditions: ['식사:단체석', '카페:디저트 맛집', '주차']);
      final notes = GroupRecommendService.conditionNotes(taste, [
        _stop('식사', '음식점 > 한식', verified: '단체석 있다는 후기 "…"'),
        _stop('카페', '음식점 > 카페 > 커피전문점'),
      ]);
      expect(notes, ['단체석 맞음', '디저트 맛집 안 맞음', '주차 모름']);
    });

    test('못 먹는 것·피할 것에 걸리면 절반', () {
      final sushi = _stop('식사', '음식점 > 일식 > 초밥,롤');
      expect(_score(const MemberTaste(foods: ['일식']), [sushi]), 1.0);
      expect(_score(const MemberTaste(foods: ['일식'], dietary: ['회·날것']), [sushi]), 0.5);
      // 2026-12-08: 직접 고른 활동(게임·오락 → 노래방)은 시끄러운 곳을 피했어도 깎지 않는다 (광화문 모임)
      expect(
        _score(const MemberTaste(activities: ['게임·오락'], avoid: ['시끄러운 곳']), [_stop('활동', '문화,예술 > 노래방')]),
        1.0,
      );
      expect(
        _score(const MemberTaste(activities: ['전시'], avoid: ['시끄러운 곳']), [_stop('활동', '문화,예술 > 노래방')]),
        0.15,
      );
      expect(_score(const MemberTaste(foods: ['양식'], avoid: ['너무 비싼 곳']), [_stop('식사', '음식점 > 양식', price: 3)]), 0.5);
    });

    test('걷기 싫다고 했으면 오래 걷는 코스가 낮다', () {
      const lazy = MemberTaste(avoid: ['걷는 거리가 먼 곳']);
      expect(_score(lazy, [vietnamese], walk: 10), 1.0);
      expect(_score(lazy, [vietnamese], walk: 25), closeTo(0.3, 1e-9));
    });

    test('2명 모임: 아무도 크게 아쉽지 않은 코스가 달라진다', () {
      // 둘 다 아시아 음식이라 예전(음식만)에는 A·B 모두 1.0으로 같았다.
      const soj = MemberTaste(foods: ['아시아'], activities: ['전시']);
      // 2026-12-03: '공연·영화' → '영화'
      const kim = MemberTaste(foods: ['아시아'], activities: ['영화']);
      double lowest(List<SatisfactionStop> course) =>
          [_score(soj, course), _score(kim, course)].reduce((a, b) => a < b ? a : b);
      final a = [vietnamese, museum];
      final b = [vietnamese, cinema];
      expect(lowest(a), lowest(b)); // 한 명씩 아쉬움 → 같다
      // 전시도 하는 영화관 (둘 다 만족)
      final c = [vietnamese, _stop('활동', '문화,예술 > 영화,영상 > 영화관', name: '아트시네마 갤러리')];
      expect(lowest(c), greaterThan(lowest(a))); // 둘 다 만족하는 곳이 더 높다
    });

    test('Google 한 줄 정보에서 가격대 읽기', () {
      expect(GroupRecommendService.priceRankOf('평점 4.5(120) · 보통 가격'), 2);
      expect(GroupRecommendService.priceRankOf('리뷰 3개뿐 · 저렴한 편'), 1);
      expect(GroupRecommendService.priceRankOf('평점 4.2(90) · 매우 비쌈'), 4);
      expect(GroupRecommendService.priceRankOf('평점 4.0(10)'), isNull);
    });

    test('1인 가격 범위가 붙어도, 범위만 있어도 가격대를 읽는다', () {
      expect(GroupRecommendService.priceRankOf('평점 4.5(120) · 보통 가격(1인 2~3만원)'), 2);
      expect(GroupRecommendService.priceRankOf('평점 4.4(80) · 1인 1~2만원'), 1);
      expect(GroupRecommendService.priceRankOf('1인 ~1만원'), 1);
      expect(GroupRecommendService.priceRankOf('1인 2~3만원'), 2);
      expect(GroupRecommendService.priceRankOf('1인 3~5만원'), 3);
      expect(GroupRecommendService.priceRankOf('1인 5만원~'), 4);
    });

    test("메모로 싫다고 한 음식('고기 말고')의 식당이면 절반", () {
      final bbq = _stop('식사', '음식점 > 한식 > 육류,고기 > 삼겹살');
      expect(_score(const MemberTaste(foods: ['한식']), [bbq]), 1.0);
      expect(_score(const MemberTaste(foods: ['한식'], dislikes: ['고기']), [bbq]), 0.5);
      // 식사 칸이 아니면 보지 않는다
      expect(_score(const MemberTaste(dislikes: ['고기']), [_stop('활동', '문화,예술 > 고기박물관')]), 0.6);
    });

    test("웨이팅·사람 많은 곳을 피하면 '웨이팅 후기 많음'인 곳이 있을 때 절반", () {
      const noWait = MemberTaste(avoid: ['웨이팅이 긴 곳']);
      expect(_score(noWait, [_stop('식사', '음식점 > 한식')]), 0.6);
      expect(_score(noWait, [_stop('식사', '음식점 > 한식', busy: true)]), closeTo(0.3, 1e-9));
      expect(_score(const MemberTaste(avoid: ['사람이 많은 곳']), [_stop('식사', '음식점 > 한식', busy: true)]),
          closeTo(0.3, 1e-9));
      // 사람이 많은 곳은 활동 칸에서는 깎지 않는다 (전시·팝업은 사람이 있는 게 당연), 웨이팅은 활동 칸도 깎는다
      final popup = _stop('활동', '이벤트 > 팝업스토어', busy: true);
      expect(_score(const MemberTaste(avoid: ['사람이 많은 곳']), [popup]), 0.6);
      expect(_score(const MemberTaste(avoid: ['웨이팅이 긴 곳']), [popup]), closeTo(0.3, 1e-9));
      expect(GroupRecommendService.busyOf('평점 4.6(900) · 웨이팅 후기 많음'), isTrue);
      expect(GroupRecommendService.busyOf('평점 4.6(900)'), isFalse);
    });

    test('시끄러운 곳: 혼자 추천과 같은 업종 목록(포장마차 포함)으로 깎는다', () {
      const quietPlease = MemberTaste(avoid: ['시끄러운 곳']);
      expect(_score(quietPlease, [_stop('술집', '음식점 > 술집 > 실내포장마차')]), closeTo(0.3, 1e-9));
      expect(_score(quietPlease, [_stop('술집', '음식점 > 술집 > 와인바')]), 0.6);
    });
  });

  group('모임 답 합치기', () {
    GroupSurveyAnswer answer({String? budget, String note = '', String dietaryNote = ''}) => GroupSurveyAnswer(
          preferences: UserPreferences(budget: budget, dietaryNote: dietaryNote),
          note: note,
        );

    test('예산은 고른 사람 중 가장 낮은 것 (새 선택지 2~3만원 포함)', () {
      expect(GroupRecommendService.lowestBudget([answer(budget: '3~5만원'), answer(budget: '2~3만원')]), '2~3만원');
      expect(GroupRecommendService.lowestBudget([answer(budget: '2~3만원'), answer()]), '2~3만원');
      expect(GroupRecommendService.lowestBudget([answer(), answer()]), isNull);
    });

    test("AI가 읽는 메모에 저장된 '그 밖에 못 먹는 음식'도 들어간다", () {
      expect(GroupRecommendService.memoText(answer(note: '많이 걷기 싫어요', dietaryNote: '새우, 오이')),
          '많이 걷기 싫어요 / 못 먹는 음식: 새우, 오이');
      expect(GroupRecommendService.memoText(answer(dietaryNote: '오이')), '못 먹는 음식: 오이');
      expect(GroupRecommendService.memoText(answer()), '');
    });

    test('메모에서 읽은 음식은 한 단어만 받는다', () {
      expect(GroupAiService.memoFood(' 고기 '), '고기');
      expect(GroupAiService.memoFood('"마라탕"'), '마라탕');
      expect(GroupAiService.memoFood('매운 거 빼고 다'), isNull);
      expect(GroupAiService.memoFood(''), isNull);
    });
  });

  group("술집(2차) 칸과 '술자리' 피하기", () {
    test('한 명이라도 술자리를 피하면 술집 대신 카페로, 누군지는 밝히지 않는다', () {
      final order = ['식사', '술집'];
      final notice = GroupRecommendService.replaceBarSlot(order, ['걷는 거리가 먼 곳', '술자리']);
      expect(order, ['식사', '카페']);
      expect(notice, contains('술집 대신 카페로'));
    });

    test("술집 칸 '조용한 바'는 와인바가 맞고 호프·포차는 덜 맞는다 (2026-12-03 분위기 대신)", () {
      const quiet = MemberTaste(conditions: ['술집:조용한 바']);
      final wineBar = _score(quiet, [_stop('술집', '음식점 > 술집 > 와인바')]);
      final pub = _score(quiet, [_stop('술집', '음식점 > 술집 > 호프,요식주점')]);
      final pocha = _score(quiet, [_stop('술집', '음식점 > 술집 > 실내포장마차')]);
      expect(wineBar, 1.0);
      expect(pub, lessThan(wineBar));
      expect(pocha, lessThan(wineBar));
      // 코스에 술집 칸이 없으면 그 조건은 점수에 넣지 않는다
      expect(_score(quiet, [_stop('활동', '음식점 > 술집 > 와인바')]), 0.6);
    });

    test('카페가 이미 있으면 활동으로, 아무도 안 피하면 그대로', () {
      final withCafe = ['식사', '카페', '술집'];
      expect(GroupRecommendService.replaceBarSlot(withCafe, ['술자리']), contains('활동으로'));
      expect(withCafe, ['식사', '카페', '활동']);

      final ok = ['식사', '술집'];
      expect(GroupRecommendService.replaceBarSlot(ok, ['시끄러운 곳']), isEmpty);
      expect(ok, ['식사', '술집']);
    });
  });

  group('피할 요소·못 먹는 음식 업종 판단 (검색 제외와 같은 기준)', () {
    test('키워드와 정확히 같은 단계', () {
      expect(CourseApiService.isExcludedCategory('음식점 > 술집 > 호프,요리주점', ['술자리']), isTrue);
      expect(CourseApiService.isExcludedCategory('음식점 > 한식 > 해물,생선 > 회', ['회·날것']), isTrue);
      expect(CourseApiService.isExcludedCategory('음식점 > 한식 > 국수', ['회·날것']), isFalse);
      expect(CourseApiService.isExcludedCategory('음식점 > 술집', []), isFalse);
    });

    test('밀가루·유제품·고수: 그 재료가 주메뉴인 업종 (카카오 업종 실측값)', () {
      bool out(String category, String reason) => CourseApiService.isExcludedCategory(category, [reason]);
      expect(out('음식점 > 간식 > 제과,베이커리', '밀가루'), isTrue);
      expect(out('음식점 > 한식 > 국수 > 칼국수', '밀가루'), isTrue);
      expect(out('음식점 > 한식 > 국수', '밀가루'), isTrue);
      expect(out('음식점 > 일식 > 일본식라면', '밀가루'), isTrue);
      expect(out('음식점 > 양식 > 이탈리안', '밀가루'), isTrue);
      // 쌀국수(베트남 음식)는 밀가루가 아니라서 빼지 않는다
      expect(out('음식점 > 아시아음식 > 동남아음식 > 베트남음식 > 쌀국수', '밀가루'), isFalse);
      expect(out('음식점 > 카페 > 커피전문점', '밀가루'), isFalse);

      expect(out('음식점 > 간식 > 아이스크림', '유제품'), isTrue);
      expect(out('음식점 > 카페 > 커피전문점', '유제품'), isFalse);

      expect(out('음식점 > 아시아음식 > 동남아음식 > 베트남음식', '고수'), isTrue);
      expect(out('음식점 > 양식 > 멕시칸,브라질', '고수'), isTrue);
      expect(out('음식점 > 한식 > 국밥', '고수'), isFalse);

      // 견과류는 주메뉴로 파는 업종이 없어서 업종으로는 빼지 않는다 (AI와 결과 화면 안내로)
      expect(out('음식점 > 간식 > 제과,베이커리', '견과류'), isFalse);
    });

    test("'시끄러운 곳' 업종 단어. 백화점·복합쇼핑몰은 '사람이 많은 곳'이어도 업종만으로 빼거나 깎지 않는다", () {
      expect(CourseApiService.hitsAvoidWords('가정,생활 > 노래방', ['시끄러운 곳']), isTrue);
      expect(CourseApiService.hitsAvoidWords('음식점 > 술집 > 호프,요리주점', ['시끄러운 곳']), isTrue);
      expect(CourseApiService.hitsAvoidWords('가정,생활 > 백화점 > 현대백화점', ['사람이 많은 곳']), isFalse);
      expect(CourseApiService.hitsAvoidWords('가정,생활 > 복합쇼핑몰', ['사람이 많은 곳']), isFalse);
      expect(CourseApiService.hitsAvoidWords('문화,예술 > 미술관', ['시끄러운 곳', '사람이 많은 곳']), isFalse);
      // 만족도도 깎지 않는다
      expect(_score(const MemberTaste(avoid: ['사람이 많은 곳']), [_stop('활동', '가정,생활 > 복합쇼핑몰')]), 0.6);
    });
  });
}
