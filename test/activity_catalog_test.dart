import 'package:course_app/data/activity_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-03 활동 세분화 A안: 활동 표 (reports/활동 카테고리 세분화 안 2026-12-02.md)
void main() {
  group('표 모양', () {
    test('대분류 11개 · 고를 수 있는 활동 56개(하위 55개 + 하위 없는 영화), 이름은 모두 서로 다르다', () {
      expect(ActivityCatalog.groupNames, [
        '놀이', '운동', '만들기', '전시', '영화', '구경·쇼핑', '산책·명소', '책·음악', '동물', '이색 체험', '쉼',
      ]);
      final kinds = [for (final g in ActivityCatalog.groups) ...g.kinds.map((k) => k.label)];
      expect(kinds.length, 55);
      final all = [...ActivityCatalog.groupNames, ...kinds];
      expect(all.toSet().length, all.length);
      // 공연은 12/02 회의로 뺐다. 영화는 하위 칩이 없다
      expect(ActivityCatalog.group('영화')!.kinds, isEmpty);
      expect(all.any((n) => n.contains('공연') || n.contains('스탠드업')), isFalse);
    });

    test('하위마다 검색어가 있고, 시간대 표시는 낮·저녁·밤 세 글자', () {
      for (final g in ActivityCatalog.groups) {
        for (final k in g.kinds) {
          expect(k.queries, isNotEmpty, reason: k.label);
          expect(RegExp(r'^[opx]{3}$').hasMatch(k.hours), isTrue, reason: k.label);
          expect(k.badge == null || ActivityCatalog.badgeLegend.containsKey(k.badge), isTrue, reason: k.label);
        }
      }
    });
  });

  group('저장값 옮기기 (5.6)', () {
    test('예전 칩 8개를 새 이름으로', () {
      expect(
        ActivityCatalog.migrate(['전시', '산책', '쇼핑', '체험·공방', '게임·오락', '독서', '공연·영화']),
        ['전시', '산책·명소', '구경·쇼핑', '만들기', '놀이', '책·음악', '영화'],
      );
      // 야경은 산책·명소의 하위 '전망대·야경'으로
      expect(ActivityCatalog.migrate(['야경']), ['전망대·야경']);
    });

    test('하위를 고른 대분류의 알아서는 빼고, 표에 없는 값은 버린다', () {
      // 산책 + 야경 → 산책·명소(알아서) + 전망대·야경 → 하위가 있으니 전망대·야경만
      expect(ActivityCatalog.migrate(['산책', '야경']), ['전망대·야경']);
      expect(ActivityCatalog.migrate(['운동', '클라이밍', '볼링', '전시']), ['클라이밍', '볼링', '전시']);
      expect(ActivityCatalog.migrate(['영화', '공연·영화', '없는 활동']), ['영화']);
    });
  });

  group('검색어', () {
    test('예전 칩에서 옮긴 대분류는 예전 검색어 그대로', () {
      expect(ActivityCatalog.queriesFor('전시'), ['전시', '미술관', '갤러리']);
      expect(ActivityCatalog.queriesFor('산책'), ['가볼만한곳', '공원', '산책로']);
      expect(ActivityCatalog.queriesFor('쇼핑'), ['백화점', '복합쇼핑몰', '소품샵', '팝업스토어', '아울렛']);
      expect(ActivityCatalog.queriesFor('체험·공방'), ['원데이클래스', '반지공방', '향수공방', '도자기공방']);
      expect(ActivityCatalog.queriesFor('게임·오락'), ['보드게임카페', '방탈출', '오락실']);
      expect(ActivityCatalog.queriesFor('야경'), ['전망대', '가볼만한곳']);
      expect(ActivityCatalog.queriesFor('영화'), ['영화관']);
      expect(ActivityCatalog.queriesFor('없는 활동'), isEmpty);
    });

    test('하위를 고르면 그 하위 검색어만', () {
      expect(ActivityCatalog.queriesFor('클라이밍'), ['클라이밍']);
      expect(ActivityCatalog.queriesFor('사격·양궁'), ['사격장', '양궁카페']);
      expect(ActivityCatalog.queriesFor('강아지카페'), ['애견카페']);
    });

    test('알아서는 누구와에 맞지 않는 하위의 검색어를 빼고, 그 사람에게만 맞는 하위를 앞에', () {
      expect(ActivityCatalog.queriesFor('쉼', who: ['연인']), isNot(contains('사우나')));
      expect(ActivityCatalog.queriesFor('쉼', who: ['연인']), isNot(contains('수면카페')));
      expect(ActivityCatalog.queriesFor('쉼', who: ['혼자']).first, '수면카페');
      expect(ActivityCatalog.queriesFor('운동', who: ['아이와 함께']), isNot(contains('스크린골프')));
      expect(ActivityCatalog.queriesFor('동물', who: ['반려동물과']).first, '반려견놀이터');
      expect(ActivityCatalog.queriesFor('동물'), isNot(contains('반려견놀이터')));
    });

    // 2026-12-07 사용자 요청: 고른 것을 대분류로 바꾸지 않는다 (인형뽑기·가챠를 골랐는데 놀이 검색어로 보드게임카페 '레드버튼')
    test('잠깐 하위도 고른 그대로 찾는다 (대분류 검색어로 바꾸지 않는다). 알아서에는 잠깐 하위가 없다', () {
      expect(ActivityCatalog.queriesFor('인형뽑기·가챠'), ['가챠샵', '인형뽑기']);
      expect(ActivityCatalog.queriesFor('셀프사진관'), ['셀프사진관']);
      expect(ActivityCatalog.queriesFor('이색 체험'), isNot(contains('셀프사진관')));
      expect(ActivityCatalog.queriesFor('놀이'), isNot(contains('가챠샵')));
      expect(ActivityCatalog.shortKinds(['셀프사진관', '클라이밍', '인형뽑기·가챠']).map((k) => k.label),
          ['셀프사진관', '인형뽑기·가챠']);
    });

    test('활동 칸에서 지킬 값: 잠깐만 고르면 그대로, 다른 활동도 고르면 한 칸은 그 활동 (잠깐은 가는 길에)', () {
      expect(ActivityCatalog.slotValues(['인형뽑기·가챠']), ['인형뽑기·가챠']);
      expect(ActivityCatalog.slotValues(['셀프사진관', '인형뽑기·가챠']), ['셀프사진관', '인형뽑기·가챠']);
      expect(ActivityCatalog.slotValues(['셀프사진관', '사주·타로']), ['사주·타로']);
      expect(ActivityCatalog.slotValues(['인형뽑기·가챠', '전시', '전시']), ['전시']);
      expect(ActivityCatalog.slotValues(['산책', '놀이']), ['산책', '놀이'], reason: '예전 칩·대분류는 그대로');
      expect(ActivityCatalog.slotValues(const <String>[]), isEmpty);
    });

    test('근처에 없을 때 같은 대분류에서 대신 찾을 검색어', () {
      expect(ActivityCatalog.fallbackQueries('스케이트'), ['볼링장', '당구장']);
      expect(ActivityCatalog.fallbackQueries('볼링'), ['당구장', '탁구장']);
      expect(ActivityCatalog.fallbackQueries('전시'), isEmpty);
    });
  });

  group('맞는 곳인지 (카카오 실측 업종)', () {
    bool m(String value, String category, String name) => ActivityCatalog.matchesValue(value, category, name);

    test('운동', () {
      expect(m('볼링', '스포츠,레저 > 볼링 > 볼링장', '홍대볼링장'), isTrue);
      expect(m('당구·포켓볼', '스포츠,레저 > 당구 > 당구장,포켓볼', '큐브당구클럽'), isTrue);
      expect(m('클라이밍', '스포츠,레저 > 클라이밍', '더클라임 연남점'), isTrue);
      expect(m('스크린골프', '스포츠,레저 > 골프 > 골프연습장 > 스크린골프연습장', '골프존파크 홍대점'), isTrue);
      expect(m('사격·양궁', '스포츠,레저 > 스포츠시설 > 사격,궁도', '홍대 실내사격장'), isTrue);
      expect(m('운동', '스포츠,레저 > 탁구 > 탁구장', '무인탁구장'), isTrue);
      expect(m('운동', '음식점 > 한식', '볼링 뒤 고깃집 아님'), isTrue, reason: '대분류 판단은 낱말만 본다 (칸 맞추기는 엔진이 따로)');
    });

    test('이름만 같은 가게는 아니다', () {
      expect(m('반지', '가정,생활 > 미술,공예', '연남 반지공방'), isTrue);
      expect(m('반지', '쇼핑 > 보석,귀금속', '골드반지'), isFalse);
      expect(m('숲길·하천·호수', '여행 > 관광,명소 > 하천', '청계천'), isTrue);
      expect(m('숲길·하천·호수', '여행 > 공원 > 도시근린공원', '경의선숲길'), isTrue);
      expect(m('숲길·하천·호수', '서비스,산업 > 법률,세무 > 법무사', '호수법무사'), isFalse);
      expect(m('숲길·하천·호수', '가정,생활 > 편의점 > GS25', 'GS25 경의선숲길점'), isFalse);
      expect(m('전통시장', '가정,생활 > 시장', '망원시장'), isTrue);
      expect(m('전통시장', '가정,생활 > 시장', '경동건어물시장'), isFalse);
      expect(m('사우나', '가정,생활 > 목욕탕,사우나', '신촌사우나'), isTrue);
      expect(m('사우나', '가정,생활 > 목욕탕,사우나', '그랜드호텔 사우나'), isFalse);
      expect(m('플스방', '가정,생활 > 여가시설 > 게임방,PC방', '플스방 신촌점'), isTrue);
      expect(m('플스방', '가정,생활 > 여가시설 > 멀티방', '홍대 멀티방 PS5'), isFalse);
      expect(m('문구·굿즈', '가정,생활 > 문구,사무용품 > 디자인문구', '오브젝트'), isTrue);
      expect(m('문구·굿즈', '가정,생활 > 문구,사무용품', '대교문구'), isFalse);
      expect(m('갤러리', '가정,생활 > 미술,공예 > 화랑', '갤러리 소소'), isTrue);
      expect(m('갤러리', '서비스,산업 > 미용 > 미용실', '헤어갤러리'), isFalse);
    });

    test('예전 칩 이름으로도 판단한다 (모임 만족도·엔진)', () {
      expect(m('쇼핑', '가정,생활 > 생활용품점 > 인테리어장식판매', '오브젝트'), isTrue);
      expect(m('게임·오락', '음식점 > 카페 > 테마카페 > 보드게임카페', '레드버튼'), isTrue);
      expect(m('게임·오락', '음식점 > 카페 > 커피전문점 > 스타벅스', '스타벅스'), isFalse);
      expect(m('산책', '여행 > 관광,명소 > 테마거리', '연트럴파크'), isTrue);
      expect(m('독서', '문화,예술 > 도서 > 서점', '동양서림'), isTrue);
    });
  });

  group('누구와', () {
    test('하위마다 맞지 않는 사람', () {
      expect(ActivityCatalog.suitsPlace('가정,생활 > 목욕탕,사우나', '신촌사우나', ['연인']), isFalse);
      expect(ActivityCatalog.suitsPlace('가정,생활 > 목욕탕,사우나', '신촌사우나', ['혼자']), isTrue);
      expect(ActivityCatalog.suitsPlace('음식점 > 카페 > 테마카페', '안마의자카페 쉼', ['친구']), isFalse);
      expect(ActivityCatalog.suitsPlace('음식점 > 카페 > 테마카페', '안마의자카페 쉼', ['혼자']), isTrue);
      expect(ActivityCatalog.suitsPlace('가정,생활 > 반려동물 > 반려견놀이터', '망원 반려견놀이터', ['연인']), isFalse);
      expect(ActivityCatalog.suitsPlace('가정,생활 > 반려동물 > 반려견놀이터', '망원 반려견놀이터', ['반려동물과']), isTrue);
      expect(ActivityCatalog.suitsPlace('스포츠,레저 > 볼링 > 볼링장', '홍대볼링장', ['부모님']), isTrue);
    });

    test('하위를 직접 고른 것만 따로 센다', () {
      expect(ActivityCatalog.picksKindOf(['사우나'], '가정,생활 > 목욕탕,사우나', '신촌사우나'), isTrue);
      expect(ActivityCatalog.picksKindOf(['쉼'], '가정,생활 > 목욕탕,사우나', '신촌사우나'), isFalse);
      expect(ActivityCatalog.picksGroup(['클라이밍'], '운동'), isTrue);
      expect(ActivityCatalog.picksGroup(['독서'], '책·음악'), isTrue);
    });
  });

  group('시간', () {
    DateTime at(int h, [int m = 0]) => DateTime(2026, 12, 5, h, m);

    test('저녁(17:30)·밤(20:00)부터 대부분 닫는 하위의 검색어', () {
      expect(ActivityCatalog.queryClosedAt('반지공방', at(15)), isFalse);
      expect(ActivityCatalog.queryClosedAt('반지공방', at(17, 40)), isTrue);
      expect(ActivityCatalog.queryClosedAt('클라이밍', at(19)), isFalse);
      expect(ActivityCatalog.queryClosedAt('클라이밍', at(20, 30)), isTrue);
      expect(ActivityCatalog.queryClosedAt('클라이밍', at(2)), isTrue);
      expect(ActivityCatalog.queryClosedAt('볼링장', at(23)), isFalse);
      expect(ActivityCatalog.queryClosedAt('숲길', at(22)), isFalse);
      expect(ActivityCatalog.queryClosedAt('원데이클래스', at(20)), isFalse, reason: '표에 없는 검색어는 엔진 규칙이 본다');
    });

    test('설문 칩 흐리게: 그 시간대에 x인 하위', () {
      final gallery = ActivityCatalog.kind('갤러리')!;
      expect(ActivityCatalog.closedInBand(gallery, 0), isFalse);
      expect(ActivityCatalog.closedInBand(gallery, 1), isTrue);
      expect(ActivityCatalog.closedInBand(ActivityCatalog.kind('도자기')!, 1), isFalse, reason: '저녁은 일부만(p)이라 흐리게 하지 않는다');
      expect(ActivityCatalog.closedInBand(ActivityCatalog.kind('도자기')!, 2), isTrue);
      expect(ActivityCatalog.closedInBand(ActivityCatalog.kind('볼링')!, 2), isFalse);
    });

    test('오래 걸리는 것: 영화·찜질방·한복 입기', () {
      expect(ActivityCatalog.longChoices(['영화', '찜질방', '클라이밍', '한복 입기']), ['영화', '찜질방', '한복 입기']);
      expect(ActivityCatalog.longChoices(['공연·영화']), ['영화']);
      expect(ActivityCatalog.isLongQuery('찜질방'), isTrue);
      expect(ActivityCatalog.isLongQuery('영화관'), isTrue);
      expect(ActivityCatalog.isLongQuery('볼링장'), isFalse);
      expect(ActivityCatalog.isLongPlace('가정,생활 > 목욕탕,사우나 > 찜질방', '드래곤힐스파'), isTrue);
    });
  });

  group('엔진 연결', () {
    test('새 검색어 결과는 그 하위에 맞는 곳만 남긴다', () {
      expect(ActivityCatalog.keepsQueryResult('호수', '서비스,산업 > 법률,세무 > 법무사', '호수법무사'), isFalse);
      expect(ActivityCatalog.keepsQueryResult('호수', '여행 > 관광,명소 > 호수', '석촌호수'), isTrue);
      expect(ActivityCatalog.keepsQueryResult('문구점', '가정,생활 > 문구,사무용품', '대교문구'), isFalse);
      expect(ActivityCatalog.keepsQueryResult('가볼만한곳', '여행 > 관광,명소 > 테마거리', '샤로수길'), isTrue);
      expect(ActivityCatalog.keepsQueryResult('맛집', '음식점 > 한식', '아무 식당'), isTrue);
    });

    test('잡음 업종이어도 남길 곳 (5.4)', () {
      expect(ActivityCatalog.liftsNoise('PC방', ['가정,생활', '여가시설', '게임방,PC방'], '플스방 신촌점'), isTrue);
      expect(ActivityCatalog.liftsNoise('PC방', ['가정,생활', '여가시설', '게임방,PC방'], '레드PC방'), isFalse);
      expect(ActivityCatalog.liftsNoise('미용', ['서비스,산업', '미용'], '연남 퍼스널컬러'), isTrue);
      expect(ActivityCatalog.liftsNoise('사무용품', ['가정,생활', '문구,사무용품', '디자인문구'], '오브젝트'), isTrue);
      expect(ActivityCatalog.liftsNoise('사무용품', ['가정,생활', '문구,사무용품'], '대교문구'), isFalse);
    });

    test('공원을 바란 것·만화카페를 넣어도 되는 것', () {
      expect(ActivityCatalog.wantsNature(['산책']), isTrue);
      expect(ActivityCatalog.wantsNature(['숲길·하천·호수']), isTrue);
      expect(ActivityCatalog.wantsNature(['전망대·야경']), isFalse);
      expect(ActivityCatalog.wantsNature(['야경']), isFalse);
      expect(ActivityCatalog.allowsReadingCafe(['쉼']), isTrue);
      expect(ActivityCatalog.allowsReadingCafe(['만화카페']), isTrue);
      expect(ActivityCatalog.allowsReadingCafe(['독서']), isFalse, reason: '북카페는 카페 칸에 둔다');
    });

    test('AI에게 보낼 한 줄', () {
      expect(ActivityCatalog.describe(['운동', '클라이밍', '영화', '야경']), '운동 중 아무거나, 클라이밍, 영화, 전망대·야경');
    });
  });
}
