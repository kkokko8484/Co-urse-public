import 'package:course_app/data/han_river_parks.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-05 한강공원 규칙: "광장이나 공원 그런 건 사용자가 고른 거리 안에 한강공원이 있으면 무조건 한강공원으로"

KakaoPlace _place(String name, String category, {String id = ''}) => KakaoPlace(
      id: id.isEmpty ? name : id,
      name: name,
      categoryName: category,
      addressName: '서울 마포구 망원동 1',
      roadAddressName: '',
      phone: '',
      placeUrl: '',
      x: 126.91,
      y: 37.55,
      distance: 0,
    );

// 좌표 (경도, 위도)
const _mangwonStation = (126.9105, 37.5561); // 망원역: 망원한강공원까지 직선 1.1km 남짓
const _mangwonGate = (126.9075, 37.5480); // 망원한강공원 들어가는 길 (공원 지점에서 200m 안)
const _hongdae = (126.9237, 37.5571); // 홍대입구역: 걸어서는 멀고(어림 29분), 대중교통 어림 18분
const _jamsilLotte = (127.1000, 37.5112); // 롯데월드: 잠실한강공원이 가장 가깝다
const _seongbuk = (127.0170, 37.5890); // 성북구 안쪽: 한강공원이 멀다

CourseFlowData _ride({
  List<String> activities = const ['큰 공원'],
  TransportMode mode = TransportMode.transit,
  int hour = 15,
  int hours = 4,
}) =>
    CourseFlowData(mode: FlowMode.solo)
      ..date = DateTime(2026, 12, 6)
      ..startTime = TimeOfDay(hour: hour, minute: 0)
      ..durationHours = hours
      ..transportMode = mode
      ..reachRange = ReachRange.within20
      ..activities.addAll(activities);

void main() {
  group('광장·공원 같은 곳인지 (카카오 업종만)', () {
    test('공원·광장·하천·호수·숲·도보여행은 바꾼다', () {
      expect(HanRiverParks.isParkLike('여행 > 공원 > 도시근린공원'), isTrue);
      expect(HanRiverParks.isParkLike('여행 > 공원'), isTrue);
      expect(HanRiverParks.isParkLike('여행 > 공원 > 어린이공원'), isTrue);
      expect(HanRiverParks.isParkLike('여행 > 관광,명소 > 광장'), isTrue);
      expect(HanRiverParks.isParkLike('여행 > 관광,명소 > 도보여행'), isTrue);
      expect(HanRiverParks.isParkLike('여행 > 관광,명소 > 하천'), isTrue);
    });

    test('놀이공원·테마파크·수목원·식물원·고궁, 이름만 광장인 가게는 바꾸지 않는다', () {
      expect(HanRiverParks.isParkLike('여행 > 관광,명소 > 테마파크 > 놀이공원'), isFalse);
      expect(HanRiverParks.isParkLike('여행 > 관광,명소 > 수목원,식물원'), isFalse);
      expect(HanRiverParks.isParkLike('여행 > 관광,명소 > 고궁,궁'), isFalse);
      expect(HanRiverParks.isParkLike('음식점 > 한식'), isFalse);
      expect(HanRiverParks.shouldReplace(_place('광장시장', '쇼핑 > 시장')), isFalse);
    });

    test('한강공원은 바꾸지 않는다 (이름이나 카카오 id)', () {
      expect(HanRiverParks.isHanRiver('망원한강공원'), isTrue);
      expect(HanRiverParks.isHanRiver('여의도 한강공원 물빛광장'), isTrue);
      expect(HanRiverParks.isHanRiver('한강시민공원 잠실지구'), isTrue);
      expect(HanRiverParks.isHanRiver('망원지구', id: '8126939'), isTrue);
      expect(HanRiverParks.isHanRiver('서울숲'), isFalse);
      expect(HanRiverParks.shouldReplace(_place('서울숲', '여행 > 공원 > 도시근린공원')), isTrue);
      expect(HanRiverParks.shouldReplace(_place('망원한강공원', '여행 > 공원 > 도시근린공원', id: '8126939')), isFalse);
    });
  });

  group('가장 가까운 한강공원 지점', () {
    test('망원역 → 망원한강공원, 롯데월드 → 잠실한강공원 (공원 안 지점까지 직선)', () {
      final mangwon = HanRiverParks.nearest(_mangwonStation)!;
      expect(mangwon.park.name, '망원한강공원');
      expect(mangwon.meters, inInclusiveRange(900, 1400));
      expect(HanRiverParks.nearest(_jamsilLotte)!.park.name, '잠실한강공원');
    });

    test('긴 공원은 대표 좌표가 아니라 가까운 지점으로 잰다', () {
      final spot = HanRiverParks.nearest(_mangwonGate)!;
      expect(spot.park.name, '망원한강공원');
      expect(spot.meters, lessThan(300));
      final park = HanRiverParks.all.firstWhere((p) => p.name == '망원한강공원');
      expect(HanRiverParks.metersBetween(_mangwonGate, park.at), greaterThan(spot.meters));
    });

    test('걸어서 될 수도 있는 거리 (직선 분당 67m)', () {
      final spot = HanRiverParks.nearest(_mangwonStation)!;
      expect(HanRiverParks.maybeWalkable(spot, 20), isTrue);
      expect(HanRiverParks.maybeWalkable(spot, 10), isFalse);
    });

    test('코스 장소로 바꾸면 이름·업종·링크는 공원 것, 좌표는 들어갈 지점', () {
      final spot = HanRiverParks.nearest(_mangwonGate)!;
      final place = HanRiverParks.placeOf(spot);
      expect(place.name, '망원한강공원');
      expect(place.id, '8126939');
      expect(place.placeUrl, 'http://place.map.kakao.com/8126939');
      expect(place.categoryName, '여행 > 공원 > 도시근린공원');
      expect((place.x, place.y), spot.at);
      expect(HanRiverParks.shouldReplace(place), isFalse);
    });
  });

  group("탈것 코스의 '어디까지' 안 한강공원", () {
    final at = DateTime(2026, 12, 6, 15);

    test('대중교통 20분 안: 홍대입구에서 망원한강공원은 들고, 광나루한강공원은 들지 않는다', () {
      final names = HanRiverParks.withinReach(TransportMode.transit, 20, _hongdae, at).map((p) => p.name);
      expect(names, contains('망원한강공원'));
      expect(names, isNot(contains('광나루한강공원')));
    });

    test('걷기만이면 탈것으로 갈 한강공원은 없다', () {
      expect(HanRiverParks.withinReach(TransportMode.walk, 30, _hongdae, at), isEmpty);
    });
  });

  group('공원·산책을 바라는지', () {
    test('산책·명소 알아서·큰 공원·숲길·러닝은 공원 쪽, 수목원·방탈출은 아니다', () {
      expect(HanRiverParks.wantsParkWalk(['산책·명소']), isTrue);
      expect(HanRiverParks.wantsParkWalk(['산책']), isTrue, reason: '예전 칩 이름');
      expect(HanRiverParks.wantsParkWalk(['큰 공원']), isTrue);
      expect(HanRiverParks.wantsParkWalk(['숲길·하천·호수']), isTrue);
      expect(HanRiverParks.wantsParkWalk(['러닝·걷기']), isTrue);
      expect(HanRiverParks.wantsParkWalk(['방탈출']), isFalse);
      expect(HanRiverParks.wantsParkWalk(const []), isFalse);
    });
  });

  group('탈것 코스의 칸 순서: 한강공원은 1번에 둘 수 없어서 활동을 2번으로', () {
    test('공원을 바라고, 한강공원이 걸어서는 멀지만 어디까지 안이면 활동을 2번으로', () {
      expect(CourseApiService.hanRiverOrder(_ride(), ['활동', '카페'], _hongdae), ['카페', '활동']);
    });

    test('걷기만·순서를 직접 고름·시작 가게·공원을 안 바람·한강공원이 걸어서 가까움이면 그대로', () {
      expect(CourseApiService.hanRiverOrder(_ride(mode: TransportMode.walk), ['활동', '카페'], _hongdae), ['활동', '카페']);
      final picked = _ride()..courseSlots.addAll(['활동', '카페']);
      expect(CourseApiService.hanRiverOrder(picked, ['활동', '카페'], _hongdae), ['활동', '카페']);
      expect(CourseApiService.hanRiverOrder(_ride(), ['활동', '카페'], _hongdae, startSlot: '활동'), ['활동', '카페']);
      expect(CourseApiService.hanRiverOrder(_ride(activities: ['방탈출']), ['활동', '카페'], _hongdae), ['활동', '카페']);
      expect(CourseApiService.hanRiverOrder(_ride(), ['활동', '카페'], _mangwonGate), ['활동', '카페']);
      expect(CourseApiService.hanRiverOrder(_ride(), ['활동', '카페'], _seongbuk), ['활동', '카페'],
          reason: "'어디까지' 안에 한강공원이 없다");
    });

    test('자차는 술집이 1번이 되면 옮기지 않는다', () {
      expect(CourseApiService.hanRiverOrder(_ride(mode: TransportMode.car), ['활동', '술집'], _hongdae), ['활동', '술집']);
    });

    test('옮기면 식사가 점심·저녁 시간에서 밀려나면 옮기지 않는다', () {
      final data = _ride(hour: 10, hours: 2);
      // 10시에 활동 → 식사면 식사가 11시 넘어 시작하고, 식사 → 활동이면 10시라 점심 시간이 아니다
      expect(CourseApiService.mealFits(data, ['활동', '식사']), isTrue);
      expect(CourseApiService.mealFits(data, ['식사', '활동']), isFalse);
      expect(CourseApiService.hanRiverOrder(data, ['활동', '식사'], _hongdae), ['활동', '식사']);
    });
  });
}
