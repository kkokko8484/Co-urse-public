import 'package:course_app/services/chain_store.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-11-26 코스의 식사·카페·술집 칸에서 체인을 뺀다 (모임 후보에 본죽&비빔밥cafe가 나왔다).
/// 홈 '검증된 동네 맛집' 데이터와 같은 기준 (analysis/verified_places/scripts/build_verified.mjs).
/// 그 데이터 1,260곳에 돌려 보면 스크립트가 체인으로 본 283곳 중 278곳을 똑같이 잡는다 (나머지는 데이터 안에서 따로 찾은 작은 체인).
void main() {
  bool chain(String name, String category) => ChainStore.isChain(name, category);

  test('카카오 업종 끝이 브랜드이고 이름에 그 브랜드가 있으면 체인', () {
    expect(chain('본죽&비빔밥cafe 성수힐스테이트점', '음식점 > 한식 > 죽 > 본죽&비빔밥cafe'), isTrue);
    expect(chain('스타벅스 성수역점', '음식점 > 카페 > 커피전문점 > 스타벅스'), isTrue);
    expect(chain('맥도날드 성수DT점', '음식점 > 패스트푸드 > 맥도날드'), isTrue);
  });

  test('업종 끝이 보통 업종 이름이면 체인이 아니다 (이름에 그 말이 있어도)', () {
    expect(chain('성수일미락', '음식점 > 한식 > 육류,고기'), isFalse);
    expect(chain('소문난성수감자탕', '음식점 > 한식 > 감자탕'), isFalse);
    expect(chain('맥파이앤타이거 성수티룸', '음식점 > 카페'), isFalse);
    expect(chain('성수 삼겹살', '음식점 > 한식 > 육류,고기 > 삼겹살'), isFalse);
    expect(chain('새벽집청담점 주차장', '교통,수송 > 교통시설 > 주차장'), isFalse);
  });

  test('카카오가 브랜드로 묶지 않았어도 잘 알려진 프랜차이즈 이름으로 시작하면 체인', () {
    expect(chain('본죽 성수점', '음식점 > 한식 > 죽'), isTrue);
    expect(chain('BBQ 성수점', '음식점 > 치킨'), isTrue);
    expect(chain('김밥천국 성수점', '음식점 > 분식 > 김밥'), isTrue);
    // 두 글자 브랜드는 첫 낱말이 그 브랜드로 끝날 때만 (본죽집처럼 이어지는 이름은 아니다)
    expect(chain('본죽집', '음식점 > 한식 > 죽'), isFalse);
  });

  test("이름에 '직영점'이 있으면 그 앞 이름을 브랜드로 보고 매장 수로 가린다", () {
    // 매장 수를 모르는 브랜드는 예전처럼 체인
    expect(chain('월화고기 보라매직영점', '음식점 > 한식 > 육류,고기'), isTrue);
    // 청와옥은 9곳뿐이라 체인이 아니다
    expect(chain('청와옥 군자역직영점', '음식점 > 한식 > 순대'), isFalse);
  });

  test('매장이 30곳 안 되는 브랜드는 체인으로 보지 않는다 (2026-12-02)', () {
    expect(chain('노티드 청담', '음식점 > 간식 > 도넛 > 노티드'), isFalse); // 28곳
    expect(chain('김영모과자점 도곡타워점', '음식점 > 간식 > 제과,베이커리 > 김영모과자점'), isFalse); // 7곳
    expect(chain('하이디라오 코엑스점', '음식점 > 중식 > 훠궈 > 하이디라오'), isFalse); // 14곳
    expect(chain('소호정 본점', '음식점 > 한식 > 국수 > 칼국수 > 소호정'), isFalse); // 15곳
    // 30곳 이상이면 그대로 체인
    expect(chain('빕스 강동점', '음식점 > 양식 > 패밀리레스토랑 > 빕스'), isTrue); // 39곳
    expect(chain('테라로사 포스코센터점', '음식점 > 카페 > 커피전문점 > 테라로사'), isTrue); // 36곳
    expect(chain('샤브올데이 서울천호점', '음식점 > 샤브샤브 > 샤브올데이'), isTrue);
  });

  test('처음 보는 브랜드는 세기 전엔 체인, 카카오로 세어 적으면 체인이 아니다', () async {
    const small = KakaoPlace(
      id: '1',
      name: '새로운빵집 성수점',
      categoryName: '음식점 > 간식 > 제과,베이커리 > 새로운빵집',
      addressName: '',
      roadAddressName: '',
      phone: '',
      placeUrl: '',
      x: 127.05,
      y: 37.54,
      distance: 0,
      categoryGroupCode: 'FD6',
    );
    expect(chain(small.name, small.categoryName), isTrue);

    var calls = 0;
    await ChainStore.prepare([small, small], count: (brand, group) async {
      calls++;
      expect(brand, '새로운빵집');
      expect(group, 'FD6');
      return 4;
    });
    expect(calls, 1);
    expect(chain(small.name, small.categoryName), isFalse);

    // 다시 불러도 세지 않는다
    await ChainStore.prepare([small], count: (brand, group) async => throw StateError('다시 셌다'));

    const big = KakaoPlace(
      id: '2',
      name: '큰카페브랜드 성수점',
      categoryName: '음식점 > 카페 > 커피전문점 > 큰카페브랜드',
      addressName: '',
      roadAddressName: '',
      phone: '',
      placeUrl: '',
      x: 127.05,
      y: 37.54,
      distance: 0,
      categoryGroupCode: 'CE7',
    );
    await ChainStore.prepare([big], count: (brand, group) async {
      expect(group, 'CE7');
      return ChainStore.minChainStores;
    });
    expect(chain(big.name, big.categoryName), isTrue);

    // 세어 봤는데 한 곳도 못 찾으면(이름이 달라서) 체인으로 보고, 다시 세지 않는다
    const unmatched = KakaoPlace(
      id: '4',
      name: '이름다른브랜드 홍대점',
      categoryName: '음식점 > 술집 > 이름다른브랜드',
      addressName: '',
      roadAddressName: '',
      phone: '',
      placeUrl: '',
      x: 126.92,
      y: 37.55,
      distance: 0,
      categoryGroupCode: 'FD6',
    );
    await ChainStore.prepare([unmatched], count: (brand, group) async => 0);
    expect(chain(unmatched.name, unmatched.categoryName), isTrue);
    await ChainStore.prepare([unmatched], count: (brand, group) async => throw StateError('다시 셌다'));

    // 세다가 실패하면 모르는 채로 = 체인
    const failed = KakaoPlace(
      id: '3',
      name: '실패브랜드 성수점',
      categoryName: '음식점 > 한식 > 실패브랜드',
      addressName: '',
      roadAddressName: '',
      phone: '',
      placeUrl: '',
      x: 127.05,
      y: 37.54,
      distance: 0,
      categoryGroupCode: 'FD6',
    );
    await ChainStore.prepare([failed], count: (brand, group) async => throw Exception('연결 끊김'));
    expect(chain(failed.name, failed.categoryName), isTrue);
  });

  test('식사·카페·술집 칸만 체인을 피한다 (활동은 영화관·볼링장처럼 체인뿐인 곳이 많다)', () {
    expect(CourseApiService.avoidsChains('식사'), isTrue);
    expect(CourseApiService.avoidsChains('카페'), isTrue);
    expect(CourseApiService.avoidsChains('술집'), isTrue);
    expect(CourseApiService.avoidsChains('활동'), isFalse);
  });
}
