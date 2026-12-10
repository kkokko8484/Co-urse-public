import 'package:course_app/data/dummy_data.dart';
import 'package:course_app/data/food_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

/// '먹고 싶은 음식' 표 (2026-12-08 사용자 요청: 1·2·3순위 + 세부 종류)
void main() {
  group('표', () {
    test('갈래는 예전 칩 7개 그대로, 이름은 모두 서로 다르다', () {
      expect(FoodCatalog.groupNames, OptionSets.foodTypes);
      final names = [
        for (final g in FoodCatalog.groups) ...[g.name, for (final k in g.kinds) k.label],
      ];
      expect(names.toSet(), hasLength(names.length));
      for (final g in FoodCatalog.groups) {
        for (final k in g.kinds) {
          expect(k.queries, isNotEmpty, reason: k.label);
          expect(FoodCatalog.groupOf(k.label)!.name, g.name);
        }
      }
    });

    test('세부는 칩이라 직접 적은 음식이 아니다', () {
      expect(FoodCatalog.isKnown('국물요리'), isTrue);
      expect(FoodCatalog.isKnown('한식'), isTrue);
      expect(FoodCatalog.isKnown('퓨전'), isTrue);
      expect(FoodCatalog.isKnown('마라탕'), isFalse);
      expect(FoodCatalog.isGroup('한식'), isTrue);
      expect(FoodCatalog.isGroup('국물요리'), isFalse);
    });
  });

  group('순위', () {
    test('정리: 같은 갈래끼리 모으고, 세부를 고르면 아무거나는 빼고, 직접 적은 음식은 뒤', () {
      expect(
        FoodCatalog.normalize(['마라탕', '국물요리', '일식', '면요리', '한식', '국물요리']),
        ['국물요리', '면요리', '일식', '마라탕'],
      );
      // 예전 값: 퓨전 → 아시아, 디저트는 버린다
      expect(FoodCatalog.normalize(['퓨전', '디저트', ' 곱창 ', '']), ['아시아', '곱창']);
      // 예전 답은 4개 넘게 골랐을 수 있어서 자르지 않는다
      expect(FoodCatalog.normalize(['한식', '양식', '일식', '중식']), hasLength(4));
    });

    test('누른 순서가 순위, 직접 적은 음식은 갈래 다음 (적기만 했으면 1순위)', () {
      final foods = ['국물요리', '면요리', '일식', '마라탕'];
      expect(FoodCatalog.rankedGroups(foods), ['한식', '일식']);
      expect(FoodCatalog.levelOf(foods, '면요리'), 1);
      expect(FoodCatalog.levelOf(foods, '일식'), 2);
      expect(FoodCatalog.levelOf(foods, '마라탕'), 3);
      expect(FoodCatalog.levelOf(['마라탕', '곱창'], '곱창'), 1);
      expect(FoodCatalog.levelOf(foods, '중식'), isNull);
    });

    test('무게: 1순위 3 · 2순위 2 · 그 밖 1, 같은 갈래 세부는 나누지 않는다', () {
      final w = FoodCatalog.weights(['국물요리', '면요리', '일식']);
      expect(w['국물요리'], closeTo(3 / 8, 1e-9));
      expect(w['면요리'], closeTo(3 / 8, 1e-9));
      expect(w['일식'], closeTo(2 / 8, 1e-9));
      final three = FoodCatalog.weights(['한식', '일식', '중식', '마라탕']);
      expect(three['한식'], closeTo(3 / 7, 1e-9));
      expect(three['중식'], closeTo(1 / 7, 1e-9));
      expect(three['마라탕'], closeTo(1 / 7, 1e-9));
      expect(FoodCatalog.weights(['마라탕']), {'마라탕': 1.0});
    });

    test('한 줄 설명과 화면 목록', () {
      final foods = ['국물요리', '면요리', '일식', '마라탕'];
      expect(FoodCatalog.describe(foods), '1순위 한식(국물요리, 면요리) · 2순위 일식 · 마라탕');
      expect(FoodCatalog.describe(foods, withRank: false), '한식(국물요리, 면요리) · 일식 · 마라탕');
      expect(FoodCatalog.displayList(foods), ['1순위 한식(국물요리, 면요리)', '2순위 일식', '마라탕']);
      expect(FoodCatalog.labelOf('국물요리'), '한식 국물요리');
      expect(FoodCatalog.labelOf('마라탕'), '마라탕');
    });
  });

  group('검색어', () {
    test('갈래는 예전 칩 검색어, 세부는 그 종류, 직접 적은 음식은 이름 맛집', () {
      expect(FoodCatalog.searchTerms('한식'), ['한식 맛집', '한식']);
      expect(FoodCatalog.searchTerms('아시아'), ['아시아음식', '베트남음식', '태국음식', '인도음식']);
      expect(FoodCatalog.searchTerms('국물요리').first, '국밥');
      expect(FoodCatalog.searchTerms('마라탕'), ['마라탕 맛집', '마라탕']);
    });
  });

  group('맞는지', () {
    bool m(String value, String category, String name) => FoodCatalog.matches(value, category, name);

    test('국물요리를 골랐으면 고등어구이집은 아니다 (사용자 예시)', () {
      expect(m('국물요리', '음식점 > 한식 > 해장국', '청진옥'), isTrue);
      expect(m('국물요리', '음식점 > 한식 > 육류,고기 > 갈비', '봉피양 갈비탕'), isTrue);
      expect(m('국물요리', '음식점 > 한식 > 해물,생선', '고등어구이 정식'), isFalse);
      expect(m('생선·해물', '음식점 > 한식 > 해물,생선', '고등어구이 정식'), isTrue);
      // 한식 아무거나는 둘 다 맞다
      expect(m('한식', '음식점 > 한식 > 해물,생선', '고등어구이 정식'), isTrue);
    });

    test('고기구이: 고깃집은 맞고, 갈비탕·족발·삼계탕은 아니다', () {
      expect(m('고기구이', '음식점 > 한식 > 육류,고기 > 삼겹살', '돈사돈'), isTrue);
      expect(m('고기구이', '음식점 > 한식 > 육류,고기', '연남살롱'), isTrue);
      expect(m('고기구이', '음식점 > 한식 > 육류,고기 > 갈비', '갈비탕 명가'), isFalse);
      expect(m('고기구이', '음식점 > 한식 > 육류,고기 > 족발,보쌈', '만족오향족발'), isFalse);
      expect(m('고기구이', '음식점 > 한식 > 육류,고기 > 닭요리 > 삼계탕', '토속촌'), isFalse);
    });

    test('업종이 섞인 곳은 이름으로 가른다', () {
      expect(m('돈가스', '음식점 > 일식 > 돈까스,우동', '정돈'), isTrue);
      expect(m('돈가스', '음식점 > 일식 > 돈까스,우동', '가미우동'), isFalse);
      expect(m('덮밥·우동', '음식점 > 일식 > 돈까스,우동', '가미우동'), isTrue);
      expect(m('덮밥·우동', '음식점 > 일식 > 돈까스,우동', '최강금돈까스'), isFalse);
      expect(m('짜장·짬뽕', '음식점 > 중식 > 중국요리', '진진'), isTrue);
      expect(m('짜장·짬뽕', '음식점 > 중식 > 중국요리', '라화쿵부 마라탕'), isFalse);
      expect(m('마라탕·훠궈', '음식점 > 중식 > 중국요리', '라화쿵부 마라탕'), isTrue);
      expect(m('면요리', '음식점 > 아시아음식 > 동남아음식 > 베트남음식', '포메인 쌀국수'), isFalse);
      expect(m('쌀국수', '음식점 > 아시아음식 > 동남아음식 > 베트남음식', '포메인 쌀국수'), isTrue);
    });

    test('갈래·직접 적은 음식은 예전 규칙 (아시아는 아시아음식, 한 글자는 업종 단계가 같을 때만)', () {
      expect(m('아시아', '음식점 > 아시아음식 > 인도음식', '두르가'), isTrue);
      expect(m('아시아', '음식점 > 한식', '아시아 식당'), isFalse);
      expect(m('회', '음식점 > 한식 > 해물,생선 > 회', '바다횟집'), isTrue);
      expect(m('회', '음식점 > 한식 > 국수', '회현 칼국수'), isFalse);
      expect(m('마라탕', '음식점 > 중식', '라화쿵부 마라탕'), isTrue);
    });

    test('가장 높은 순위의 맞는 값, 같은 갈래의 다른 종류', () {
      final foods = ['국물요리', '면요리', '한식'];
      expect(FoodCatalog.bestMatch(['일식', '한식'], '음식점 > 한식 > 국수', '명동교자'), '한식');
      expect(FoodCatalog.bestMatch(foods, '음식점 > 한식 > 국수 > 칼국수', '명동교자'), '면요리');
      expect(FoodCatalog.sameGroupOther(['국물요리'], '음식점 > 한식 > 해물,생선', '고등어구이 정식'), isTrue);
      expect(FoodCatalog.sameGroupOther(['국물요리'], '음식점 > 일식 > 초밥,롤', '스시이도'), isFalse);
      expect(FoodCatalog.sameGroupOther(['한식'], '음식점 > 한식 > 해물,생선', '고등어구이 정식'), isFalse);
      expect(FoodCatalog.isKnownCuisine('음식점 > 일식 > 초밥,롤', '스시이도'), isTrue);
      expect(FoodCatalog.isKnownCuisine('음식점 > 샤브샤브', '샤브올데이'), isFalse);
    });
  });
}
