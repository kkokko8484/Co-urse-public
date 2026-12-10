import 'package:course_app/data/big_places.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-08 혼자 코스 시험 S14 (광화문역·궁·걷기 10분): 카카오 경복궁 좌표가 담 안쪽(흥례문 뒤)이라
/// 걸어서 10분 안 검색에 나오지 않았다. 궁·큰 공원은 찾는 곳에서 가장 가까운 문으로 거리를 잰다.
void main() {
  const gwanghwamunStation = (126.9768, 37.571);
  const samcheongdong = (126.9811, 37.5850);

  KakaoPlace kakao(String id, String name, String category, (double, double) at) => KakaoPlace(
        id: id,
        name: name,
        categoryName: category,
        addressName: '',
        roadAddressName: '',
        phone: '',
        placeUrl: '',
        x: at.$1,
        y: at.$2,
        distance: 0,
      );

  final gyeongbokgung = kakao(
    '18619553',
    '경복궁',
    '여행 > 관광,명소 > 문화유적 > 고궁,궁',
    (126.97689786832184, 37.577613288258206),
  );

  test('광화문역에서는 광화문, 삼청동에서는 신무문이 가장 가까운 문', () {
    final big = BigPlaces.of(gyeongbokgung)!;
    final south = BigPlaces.nearestGate(big, gwanghwamunStation);
    expect(south.gate, '광화문');
    expect(south.meters, closeTo(551, 10));
    // 카카오 대표 좌표까지는 735m라 걸어서 10분(직선 500m 안)이 아니었다
    expect(BigPlaces.metersBetween(gwanghwamunStation, big.at), closeTo(735, 10));
    expect(BigPlaces.nearestGate(big, samcheongdong).gate, '신무문');
  });

  test('문 자리로 옮겨도 id·이름·업종은 그대로, 표에 없는 곳은 null', () {
    final moved = BigPlaces.atGate(gyeongbokgung, gwanghwamunStation)!;
    expect(moved.id, '18619553');
    expect(moved.name, '경복궁');
    expect(moved.categoryName, gyeongbokgung.categoryName);
    expect((moved.x, moved.y), (126.97685309595215, 37.57596445980707));
    expect(BigPlaces.atGate(kakao('1', '청진공원', '여행 > 공원 > 도시근린공원', (126.98, 37.57)), gwanghwamunStation), isNull);
  });

  test("id가 달라도 이름이 같고 업종이 여행이면 같은 곳, '경복궁' 한정식집은 아니다", () {
    expect(BigPlaces.of(kakao('x', '경복궁', '여행 > 관광,명소 > 문화유적 > 고궁,궁', (0, 0)))?.name, '경복궁');
    expect(BigPlaces.of(kakao('y', '경복궁', '음식점 > 한식 > 한정식', (0, 0))), isNull);
    expect(BigPlaces.of(kakao('7996800', '서울 어린이 대공원 놀이 동산', '여행 > 관광,명소 > 테마파크', (0, 0)))?.name,
        '서울어린이대공원');
  });

  test('큰 공원: 여의도역에서 여의도공원 한가운데는 517m, 1출입구는 397m (걸어서 10분 = 직선 500m 안)', () {
    const yeouidoStation = (126.924397990207, 37.5217753947299);
    final park = BigPlaces.all.firstWhere((b) => b.name == '여의도공원');
    expect(BigPlaces.metersBetween(yeouidoStation, park.at), closeTo(517, 5));
    final gate = BigPlaces.nearestGate(park, yeouidoStation);
    expect(gate.gate, '1출입구');
    expect(gate.meters, closeTo(397, 5));
    expect(BigPlaces.near(yeouidoStation, 500).map((p) => p.name), contains('여의도공원'));
    // 월드컵경기장역에서 평화의공원 한가운데는 877m, 출입구3은 489m
    const worldCupStation = (126.899098148061, 37.5696355653344);
    final peace = BigPlaces.near(worldCupStation, 500).firstWhere((p) => p.name == '평화의공원');
    expect(peace.distance, closeTo(489, 5));
    expect(peace.categoryName, contains('공원'));
  });

  test('문이 반경 안인 곳만 후보로 (Google은 카카오 대표 좌표로 맞춘다)', () {
    final within600 = BigPlaces.near(gwanghwamunStation, 600);
    expect(within600.map((p) => p.name), contains('경복궁'));
    expect(within600.map((p) => p.name), isNot(contains('창덕궁')));
    final palace = within600.firstWhere((p) => p.name == '경복궁');
    expect(palace.categoryName, contains('고궁'));
    expect(BigPlaces.lookupPoint(palace), BigPlaces.of(palace)!.at);
    expect(BigPlaces.near(gwanghwamunStation, 500).map((p) => p.name), isNot(contains('경복궁')));
  });
}
