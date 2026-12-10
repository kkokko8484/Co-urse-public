// 모임 'AI에게 수정 요청하기' 칩 값 (2026-12-08 B안: AI가 묻고 칩으로 답하기)
// - 고른 값만 후보로 둔다 (파스타를 골랐는데 돈가스집, 백화점·쇼핑몰을 골랐는데 소품 가게가 들어가지 않게)
// - 활동 칸 시각에 대부분 닫는 값은 찾지 않는다 (20:40이면 소품샵·팝업은 닫고 복합쇼핑몰은 연다)
// - 말에 든 낱말로 칩 값을 찾는다 (AI가 답하지 못할 때)
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/group_request_pick.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 12/10 광화문 모임처럼 활동 칸이 20:40에 시작
  final evening = DateTime(2030, 12, 20, 20, 40);
  final afternoon = DateTime(2030, 12, 20, 14, 0);

  group('보이는 이름', () {
    test('음식 세부는 갈래와 함께, 나머지는 그대로', () {
      expect(const RequestPick('식사', '파스타').phrase, '양식 · 파스타');
      expect(const RequestPick('식사', '양식').phrase, '양식');
      expect(const RequestPick('활동', '백화점·쇼핑몰').phrase, '백화점·쇼핑몰');
      expect(const RequestPick('카페', '디저트 맛집').phrase, '디저트 맛집');
    });

    test('못 찾았다고 알릴 때 쓰는 이름', () {
      expect(const RequestPick('식사', '인도·커리').noun, '인도·커리 가게');
      expect(const RequestPick('활동', '백화점·쇼핑몰').noun, '백화점');
      expect(const RequestPick('활동', '아쿠아리움').noun, '아쿠아리움');
      expect(const RequestPick('카페', '디저트 맛집').noun, '디저트 카페');
      expect(const RequestPick('술집', '조용한 바').noun, '조용한 바');
    });
  });

  group('칩 목록', () {
    test('칸마다 처음 칩, 갈래 안의 세부, 값이 속한 갈래', () {
      expect(RequestPick.firstChoices('카페'), RequestPick.cafeValues);
      expect(RequestPick.firstChoices('술집'), RequestPick.barValues);
      expect(RequestPick.firstChoices('식사'), contains('양식'));
      expect(RequestPick.firstChoices('활동'), contains('구경·쇼핑'));
      expect(RequestPick.kindsOf('식사', '양식'), contains('파스타'));
      expect(RequestPick.kindsOf('활동', '구경·쇼핑'), containsAll(['소품샵', '백화점·쇼핑몰']));
      expect(RequestPick.kindsOf('식사', '샐러드'), isEmpty, reason: '세부가 없는 갈래는 고르면 바로 남긴다');
      expect(RequestPick.kindsOf('활동', '영화'), isEmpty);
      expect(RequestPick.groupOf('식사', '파스타'), '양식');
      expect(RequestPick.groupOf('식사', '양식'), '양식');
      expect(RequestPick.groupOf('활동', '백화점·쇼핑몰'), '구경·쇼핑');
      expect(RequestPick.groupOf('카페', '디저트 맛집'), isNull);
      expect(RequestPick.valuesOf('활동'), containsAll(['구경·쇼핑', '백화점·쇼핑몰']));
    });

    test('활동 하위만 머무는 시간이 있다', () {
      expect(RequestPick.stayOf('활동', '백화점·쇼핑몰'), (60, 120));
      expect(RequestPick.stayOf('활동', '소품샵'), (20, 40));
      expect(RequestPick.stayOf('활동', '구경·쇼핑'), isNull);
      expect(RequestPick.stayOf('식사', '파스타'), isNull);
    });
  });

  group('찾은 곳이 고른 것에 맞는지 (맞는 곳만 후보)', () {
    test('파스타를 골랐으면 돈가스집은 아니다', () {
      const pasta = RequestPick('식사', '파스타');
      expect(pasta.matches('음식점 > 일식 > 돈까스,우동', '후니도니'), isFalse);
      expect(pasta.matches('음식점 > 양식 > 이탈리안', '트라토리아 몽'), isTrue);
      expect(const RequestPick('식사', '양식').matches('음식점 > 양식 > 이탈리안', '트라토리아 몽'), isTrue);
    });

    test('백화점·쇼핑몰을 골랐으면 소품 가게는 아니다', () {
      const mall = RequestPick('활동', '백화점·쇼핑몰');
      expect(mall.matches('가정,생활 > 생활용품점 > 인테리어장식판매', '오르골하우스'), isFalse);
      expect(mall.matches('가정,생활 > 백화점 > 현대백화점', '현대백화점 본점'), isTrue);
      expect(mall.matches('가정,생활 > 복합쇼핑몰', '스타필드애비뉴'), isTrue);
    });

    test('카페·술집: 업종으로 가를 수 있는 것만 가르고, 넓은 자리·다른 곳은 그대로', () {
      expect(const RequestPick('카페', '디저트 맛집').matches('음식점 > 카페 > 디저트카페', '케이크집'), isTrue);
      expect(const RequestPick('카페', '디저트 맛집').matches('음식점 > 카페', '동네커피'), isFalse);
      expect(const RequestPick('카페', '넓은 자리').matches('음식점 > 카페', '동네커피'), isTrue);
      expect(const RequestPick('카페', '다른 카페').matches('음식점 > 카페', '동네커피'), isTrue);
      expect(const RequestPick('술집', '조용한 바').matches('음식점 > 술집 > 와인바', '와인집'), isTrue);
    });
  });

  group('검색어와 닫는 시간', () {
    test('20:40 활동 칸: 소품샵·팝업·전통시장은 닫고, 백화점·쇼핑몰은 복합쇼핑몰로만 찾는다', () {
      expect(RequestPick.closedAt('활동', '소품샵', evening), isTrue);
      expect(RequestPick.closedAt('활동', '팝업', evening), isTrue);
      expect(RequestPick.closedAt('활동', '전통시장', evening), isTrue);
      expect(RequestPick.closedAt('활동', '백화점·쇼핑몰', evening), isFalse);
      expect(RequestPick.closedAt('활동', '구경·쇼핑', evening), isFalse);
      expect(const RequestPick('활동', '백화점·쇼핑몰').queries(at: evening), ['복합쇼핑몰']);
      expect(const RequestPick('활동', '소품샵').queries(at: evening), isEmpty);
    });

    test('낮에는 닫지 않고, 식사·카페는 시각을 보지 않는다', () {
      expect(RequestPick.closedAt('활동', '소품샵', afternoon), isFalse);
      expect(const RequestPick('활동', '백화점·쇼핑몰').queries(at: afternoon), ['백화점', '복합쇼핑몰', '아울렛']);
      expect(RequestPick.closedAt('식사', '파스타', evening), isFalse);
      expect(RequestPick.closedAt('활동', '소품샵', null), isFalse);
    });

    test('칸마다 그 값의 검색어, 다른 카페·술집은 기본 검색어로 (빈 목록)', () {
      expect(const RequestPick('식사', '파스타').queries(), ['파스타', '이탈리안']);
      expect(const RequestPick('카페', '디저트 맛집').queries(), ['디저트카페', '베이커리']);
      expect(const RequestPick('술집', '조용한 바').queries(), ['와인바', '칵테일바']);
      expect(const RequestPick('카페', '다른 카페').anyOther, isTrue);
      expect(const RequestPick('카페', '다른 카페').queries(), isEmpty);
      expect(const RequestPick('카페', '디저트 맛집').anyOther, isFalse);
    });
  });

  group('말에 든 낱말로 칩 값 찾기 (AI가 답하지 못할 때)', () {
    const course = ['식사', '카페', '활동'];

    test('세부가 갈래보다 먼저, 바라지 않는 낱말은 빼고', () {
      expect(RequestPick.fromWords('고기 말고 파스타', course), [const RequestPick('식사', '파스타')]);
      expect(RequestPick.fromWords('파스타 말고 돈가스', ['식사']), [const RequestPick('식사', '돈가스')]);
      expect(RequestPick.fromWords('양식 먹고 싶어', ['식사']), [const RequestPick('식사', '양식')]);
    });

    test('활동: 하위 이름이 나오면 하위, 대분류 낱말이면 대분류', () {
      expect(RequestPick.fromWords('쇼핑하는 곳으로 바꿔 줘', course), [const RequestPick('활동', '구경·쇼핑')]);
      expect(RequestPick.fromWords('백화점 가고 싶어', course), [const RequestPick('활동', '백화점·쇼핑몰')]);
      expect(RequestPick.fromWords('미술관 가고 싶어', ['활동']), [const RequestPick('활동', '전시·미술관')]);
      expect(RequestPick.fromWords('전시 보고 싶어', ['활동']), [const RequestPick('활동', '전시')]);
    });

    test('말에 칸 이름이 하나 나오면 그 칸부터, 여럿이면 칸마다 하나', () {
      expect(RequestPick.fromWords('카페는 디저트가 맛있는 곳으로 바꾸고 싶어', course), [const RequestPick('카페', '디저트 맛집')]);
      expect(
        RequestPick.fromWords('저녁은 파스타, 카페는 디저트', ['식사', '카페']),
        [const RequestPick('식사', '파스타'), const RequestPick('카페', '디저트 맛집')],
      );
      expect(RequestPick.fromWords('너무 비싸', course), isEmpty);
    });
  });

  group('코드가 정한 답 한 줄', () {
    test('받음·못 찾음·닫음', () {
      expect(RequestReplies.taken('식사', '양식 · 파스타'), "식사를 '양식 · 파스타'로 바꾸고 싶다고 기억해 둘게요. 근처에 그런 곳이 있어요.");
      expect(RequestReplies.notFound(const RequestPick('식사', '인도·커리')), '근처에서 리뷰로 확인된 인도·커리 가게를 찾지 못했어요. 다른 걸 골라 주세요.');
      expect(RequestReplies.notFound(const RequestPick('활동', '아쿠아리움')), '근처에서 리뷰로 확인된 아쿠아리움을 찾지 못했어요. 다른 걸 골라 주세요.');
      expect(RequestReplies.notFound(const RequestPick('카페', '디저트 맛집')), '근처에서 리뷰로 확인된 디저트 카페를 찾지 못했어요. 다른 걸 골라 주세요.');
      expect(RequestReplies.closed(const RequestPick('활동', '소품샵'), evening), '소품샵은 20:40에는 대부분 닫아서 이 칸에선 찾지 않아요.');
      expect(RequestReplies.closed(const RequestPick('활동', '팝업'), evening), '팝업은 20:40에는 대부분 닫아서 이 칸에선 찾지 않아요.');
    });
  });
}
