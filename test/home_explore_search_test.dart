import 'package:course_app/models/models.dart';
import 'package:course_app/screens/course_screen.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 탐색 검색: '동'으로 끝나는 말을 동네로 옮길지 (M13)
void main() {
  const hongdae = SelectedLocation(displayName: '홍대입구역', address: '', x: 126.9245, y: 37.5575);
  const gangnam = SelectedLocation(displayName: '강남역', address: '', x: 127.0276, y: 37.4979);

  const busanUdong = KakaoAddress(addressName: '부산 해운대구 우동', roadAddressName: '', x: 129.1586, y: 35.1631);
  const gangnamSinsa = KakaoAddress(addressName: '서울 강남구 신사동', roadAddressName: '', x: 127.0204, y: 37.5163);
  const eunpyeongSinsa = KakaoAddress(addressName: '서울 은평구 신사동', roadAddressName: '', x: 126.9133, y: 37.5998);

  test("서울에서 '우동'을 치면 부산 우동으로 옮기지 않는다 (가게·음식 검색으로 넘긴다)", () {
    expect(pickNearbyArea(const [busanUdong], hongdae), isNull);
  });

  test('같은 이름 동네가 여럿이면 기준 위치에서 가장 가까운 곳을 고른다', () {
    expect(pickNearbyArea(const [gangnamSinsa, eunpyeongSinsa], hongdae), same(eunpyeongSinsa));
    expect(pickNearbyArea(const [eunpyeongSinsa, gangnamSinsa], gangnam), same(gangnamSinsa));
  });

  test('기준 위치가 없으면 전처럼 첫 결과를 쓴다', () {
    expect(pickNearbyArea(const [busanUdong, gangnamSinsa], null), same(busanUdong));
  });

  test('결과가 없으면 null', () {
    expect(pickNearbyArea(const [], hongdae), isNull);
    expect(pickNearbyArea(const [], null), isNull);
  });
}
