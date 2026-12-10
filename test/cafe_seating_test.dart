import 'package:course_app/services/cafe_seating.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/place_conditions.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-05 카페 앉을 자리: "카페는 당연히 앉아서 시간을 보낼 수 있는 곳으로만 추천해야지"
/// 글 조각은 같은 날 카카오 블로그 검색("가게 이름 + 구 + 좌석")에서 본 표현을 줄여 쓴 것이다.

ConditionPost _post(String title, String contents, {String blog = '블로그'}) =>
    (title: title, contents: contents, blog: blog);

KakaoPlace _place(String name, {String category = '음식점 > 카페', String address = '서울 성동구 성수동2가 1'}) => KakaoPlace(
      id: name,
      name: name,
      categoryName: category,
      addressName: address,
      roadAddressName: '',
      phone: '',
      placeUrl: '',
      x: 127.05,
      y: 37.54,
      distance: 0,
    );

SeatVerdict _one(String body, {String title = '테스트카페 후기'}) =>
    CafeSeating.judge([_post(title, body)], core: '테스트카페').verdict;

const _dessert = '음식점 > 카페 > 테마카페 > 디저트카페';

void main() {
  group('좌석이 없다는 말', () {
    test('포장 전용·포장 전문·좌석은 없고·홀 좌석 없음·먹고 갈 수 있는 자리 없음', () {
      expect(_one('예쁜 공간이지만 좌석 없이 포장 전용으로만 운영됩니다.'), SeatVerdict.no);
      expect(_one('영업시간 10:30-22:00 - 포장 전문 매장'), SeatVerdict.no);
      expect(_one('* 매장 형태 : 포장 전문'), SeatVerdict.no);
      expect(_one('시간여행 기분이 난다. 좌석은 없고 매대도 조그마한...'), SeatVerdict.no);
      expect(_one('앉아서 먹는 테이블이나 좌석은 따로 없어요. 포장해서 가져가는 방식'), SeatVerdict.no);
      expect(_one('홀 좌석 없음, 테이크아웃만 가능'), SeatVerdict.no);
      expect(_one('먹고 갈 수 있는 공간이 없어요'), SeatVerdict.no);
    });

    test('사람이 많아 자리가 없던 것, 포장 창구, 외부음식 금지, 어떤 좌석만 없는 것은 세지 않는다', () {
      expect(_one('주말이라 앉을 자리가 없어서 한참 기다렸어요'), SeatVerdict.unknown);
      expect(_one('빈 좌석 없이 꽉 찼다'), SeatVerdict.unknown);
      expect(_one('포장 전용 줄이 따로 있어서 금방 샀어요'), SeatVerdict.unknown);
      expect(_one('외부음식 취식 불가입니다'), SeatVerdict.unknown);
      expect(_one('콘센트 좌석은 없고 창가 자리가 예뻐요'), isNot(SeatVerdict.no));
      expect(_one('포장만 하려면 바로 살 수 있었어요'), SeatVerdict.unknown);
    });
  });

  group('좌석이 있다는 말', () {
    test('층·실내 좌석, 좌석 넉넉, 좌석수, 4인석, 테이블 수, 먹고 갈 수 있는, 바 테이블 좌석', () {
      expect(_one('빵집 1~2층 좌석 후기'), SeatVerdict.yes);
      expect(_one('먹고 가기 좋게 좌석도 넉넉하게 마련되어 있습니다'), SeatVerdict.yes);
      expect(_one('내부 밝은 분위기, 좌석수 23석, 성수점보다 넓음'), SeatVerdict.yes);
      expect(_one('테이블을 포함해 약 20 ~ 30석 정도를 보유하고 있고요'), SeatVerdict.yes);
      expect(_one('매장은 아담한데, 2인석 좌석 4-5개 정도'), SeatVerdict.yes);
      expect(_one('기타정보 - 다섯 테이블의 작은 카페'), SeatVerdict.yes);
      expect(_one('ㄷ자 바 테이블 좌석이 쭉 이어져 있어요'), SeatVerdict.yes);
      expect(_one('🪑 좌석 : 바 테이블 위주 매장 규모가 넓은 편은 아님'), SeatVerdict.yes);
      expect(_one('2층에서 먹고 가려면 대기가 있었어요'), SeatVerdict.yes);
      expect(_one('좌석도 편안해서 편하게 대화 나누기 좋아요'), SeatVerdict.yes);
    });

    test('주차 자리·밖에서 앉아 먹은 얘기는 세지 않는다', () {
      expect(_one('주차 자리가 넉넉해요'), SeatVerdict.unknown);
      expect(_one('포장해서 공원 벤치에 앉아서 먹었어요'), SeatVerdict.unknown);
      expect(_one('연트럴파크에 앉아서 먹는 것도 갬성'), SeatVerdict.unknown);
    });
  });

  group('여러 블로그를 모아 판단', () {
    test('없다는 블로그가 있으면, 있다는 블로그가 그 두 배를 넘어야 있음으로 본다', () {
      // 한정선 성수본점: 근처 다른 카페 얘기("좌석이 엄청 많고")가 섞인 글 1개, 포장 전용이라는 글 1개
      final hanjeongseon = [
        _post('성수 테스트카페 본점 웨이팅 후기｜다른 카페', '그 카페는 좌석이 엄청 많고 넓거든요', blog: 'a'),
        _post('테스트카페 매장별 가격 비교', '공간이지만 좌석 없이 포장 전용으로만 운영됩니다', blog: 'b'),
      ];
      expect(CafeSeating.judge(hanjeongseon, core: '테스트카페').verdict, SeatVerdict.no);
      final busy = [
        _post('테스트카페 후기', '포장 전용이에요', blog: 'a'),
        _post('테스트카페 후기', '2층 좌석이 넓어요', blog: 'b'),
        _post('테스트카페 후기', '좌석이 넉넉해요', blog: 'c'),
        _post('테스트카페 후기', '실내 좌석 많아요', blog: 'd'),
      ];
      expect(CafeSeating.judge(busy, core: '테스트카페').verdict, SeatVerdict.yes);
    });

    test('같은 블로그는 한 번만, 제목에 가게 이름이 없는 글은 쓰지 않는다', () {
      final posts = [
        _post('테스트카페 후기', '2층 좌석', blog: 'a'),
        _post('테스트카페 또 후기', '실내 좌석', blog: 'a'),
        _post('성수 카페 모음', '테스트카페는 좌석 없이 포장 전용', blog: 'b'),
      ];
      final seat = CafeSeating.judge(posts, core: '테스트카페');
      expect(seat.verdict, SeatVerdict.yes);
      expect(seat.yesBlogs, 1);
      expect(seat.noBlogs, 0);
    });

    test("'○○ 동네' 이름은 쓸 글이 적으면 앞부분 이름 + 그 동네 글로 다시 센다 (다른 지점 글은 뺀다)", () {
      final place = _place('얼스어스 연남', category: _dessert, address: '서울 마포구 연남동 1');
      final short = CafeSeating.shortNames(place)!;
      expect(short.core, '얼스어스');
      expect(short.area, ['연남']);
      final posts = [
        _post('[연남 카페 추천] 계절과일 카페, 얼스어스', '테이블과 좌석이 더 마련되어 있어서 공간도 꽤 넓었어요', blog: 'a'),
        _post('얼스어스 서촌점 후기', '좌석은 없고', blog: 'b'),
      ];
      expect(CafeSeating.judgePlace(place, posts).verdict, SeatVerdict.yes);
      expect(CafeSeating.shortNames(_place('스타벅스 성수역점')), isNull);
      expect(CafeSeating.shortNames(_place('카페 어니언')), isNull, reason: '앞부분이 두 글자뿐');
    });
  });

  group('카페 칸에 넣는지', () {
    const yes = SeatEvidence(SeatVerdict.yes, quote: '…2층 좌석…', yesBlogs: 2);
    const no = SeatEvidence(SeatVerdict.no, quote: '…포장 전용…', noBlogs: 1);
    const unknown = SeatEvidence.unknown();

    test('보통 카페는 없다는 후기만 없으면 넣는다', () {
      final cafe = _place('동네로스터리', category: '음식점 > 카페 > 커피전문점');
      expect(CafeSeating.needsProof(cafe), isFalse);
      expect(CafeSeating.allowed(cafe, unknown), isTrue);
      expect(CafeSeating.allowed(cafe, yes), isTrue);
      expect(CafeSeating.allowed(cafe, no), isFalse);
    });

    test('디저트카페·간식 가게·쇼핑몰 안 매장·테이크아웃 브랜드는 있다는 후기가 있어야 넣는다', () {
      final places = [
        _place('한정선 성수본점', category: _dessert),
        _place('김진환제과점', category: '음식점 > 간식 > 제과,베이커리'),
        _place('스타벅스 더현대서울(B2)R점', category: '음식점 > 카페 > 커피전문점 > 스타벅스'),
        _place('한정선 잠실롯데월드몰점', category: _dessert),
        _place('빽다방 홍대거리점', category: '음식점 > 카페 > 커피전문점 > 빽다방'),
        _place('메가MGC커피 합정역점', category: '음식점 > 카페 > 커피전문점 > 메가MGC커피'),
      ];
      for (final p in places) {
        expect(CafeSeating.needsProof(p), isTrue, reason: p.name);
        expect(CafeSeating.allowed(p, unknown), isFalse, reason: p.name);
        expect(CafeSeating.allowed(p, yes), isTrue, reason: p.name);
      }
      expect(CafeSeating.inMall(places[2]), isTrue);
      expect(CafeSeating.inMall(places[3]), isTrue);
      expect(CafeSeating.inMall(places[0]), isFalse);
    });

    test('이름이 테이크아웃·포장 전문이면 후기와 상관없이 뺀다', () {
      expect(CafeSeating.takeoutByName('커피 테이크아웃 전문점'), isTrue);
      expect(CafeSeating.takeoutByName('TAKE OUT COFFEE 성수'), isTrue);
      expect(CafeSeating.takeoutByName('포장전문 떡집'), isTrue);
      expect(CafeSeating.takeoutByName('테라로사 광화문점'), isFalse);
      expect(CafeSeating.allowed(_place('커피 테이크아웃 전문점'), yes), isFalse);
    });

    test('뺀 까닭', () {
      expect(CafeSeating.reasonFor(_place('한정선 성수본점', category: _dessert), no), contains('포장 전용'));
      expect(CafeSeating.reasonFor(_place('한정선 성수본점', category: _dessert), unknown), contains('디저트카페'));
      expect(CafeSeating.reasonFor(_place('빽다방 홍대거리점'), unknown), contains('테이크아웃 위주 브랜드'));
    });
  });

  test("다른 지점 글: 열 글자 지점 이름도 본다 ('메가MGC커피 합정역점'에 마포한강푸르지오점 글)", () {
    expect(
      PlaceConditions.otherBranch('[합정가성비커피] 메가MGC커피 마포한강푸르지오점 콘센트', '메가mgc커피', ['합정', '합정동']),
      isTrue,
    );
    expect(PlaceConditions.otherBranch('메가MGC커피 합정역점 후기', '메가mgc커피', ['합정', '합정동']), isFalse);
  });
}
