import 'package:course_app/models/models.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 분 → "HH:MM"
String _t(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

List<String> _split(int hour, int hours, List<String> kinds) =>
    CourseApiService.splitMinutes(start: hour * 60, total: hours * 60, kinds: kinds).map(_t).toList();

void main() {
  group('쇼핑할 만한 곳 (카카오 분류 실측값)', () {
    bool shop(String category) => CourseApiService.isShoppingSpot(category);

    test('백화점·복합쇼핑몰·아울렛·소품샵·팝업스토어는 쇼핑 장소', () {
      expect(shop('가정,생활 > 백화점 > 현대백화점'), isTrue);
      expect(shop('가정,생활 > 복합쇼핑몰'), isTrue);
      expect(shop('가정,생활 > 상설할인매장 > 신세계아울렛'), isTrue);
      expect(shop('가정,생활 > 생활용품점 > 인테리어장식판매'), isTrue);
      expect(shop('이벤트 > 팝업스토어'), isTrue);
    });

    test('검색에 섞여 나오는 곳은 쇼핑 장소가 아님', () {
      expect(shop('가정,생활 > 통신판매 > 인터넷쇼핑몰'), isFalse); // "쇼핑몰" 검색의 온라인몰 사무실
      expect(shop('건설,건축 > 건설자재 > 페인트,도장'), isFalse); // 성수페인트백화점
      expect(shop('가정,생활 > 식품판매 > 정육점'), isFalse); // 고기백화점
      expect(shop('가정,생활 > 생활용품점'), isFalse); // 동양백화점
    });

    GooglePlace google(int reviews) => GooglePlace(
          id: 'g',
          name: '몰',
          address: '',
          lat: 0,
          lng: 0,
          rating: 4.3,
          userRatingCount: reviews,
          primaryType: 'shopping_mall',
          googleMapsUri: '',
          photoNames: const [],
        );

    // 2026-12-10 카카오맵 리뷰 기준 500개 (카카오 리뷰 수는 Google의 절반쯤)
    test('복합쇼핑몰은 리뷰 500개 이상인 검증된 곳만 (실측: 코엑스몰 24,882 / 예스APM 29)', () {
      expect(CourseApiService.isMall('가정,생활 > 복합쇼핑몰'), isTrue);
      expect(CourseApiService.isMall('가정,생활 > 백화점 > 현대백화점'), isFalse);
      expect(CourseApiService.isVerifiedMall(google(24882)), isTrue); // 스타필드 코엑스몰
      expect(CourseApiService.isVerifiedMall(google(2188)), isTrue); // IFC몰
      expect(CourseApiService.isVerifiedMall(google(300)), isFalse); // 동네 상가
      expect(CourseApiService.isVerifiedMall(google(0)), isFalse); // 농협경제지주 온라인사업부 (사무실)
      expect(CourseApiService.isVerifiedMall(null), isFalse); // Google에 없음
    });

    test("'사람이 많은 곳'은 활동 칸에서 빼지 않는다 (사람이 있는 게 당연한 곳이라 애매해서). 웨이팅은 모든 칸", () {
      expect(CourseApiService.avoidsBusy(['사람이 많은 곳'], '활동'), isFalse);
      expect(CourseApiService.avoidsBusy(['사람이 많은 곳'], '식사'), isTrue);
      expect(CourseApiService.avoidsBusy(['사람이 많은 곳'], '카페'), isTrue);
      expect(CourseApiService.avoidsBusy(['웨이팅이 긴 곳'], '활동'), isTrue);
      expect(CourseApiService.avoidsBusy(['시끄러운 곳'], '식사'), isFalse);
    });

    test("백화점·복합쇼핑몰·아울렛은 블로그 웨이팅 얘기로 '사람 많은 곳'이라 보지 않는다 (안의 식당 얘기라서)", () {
      expect(CourseApiService.isLargeShopping('가정,생활 > 백화점 > 현대백화점'), isTrue);
      expect(CourseApiService.isLargeShopping('가정,생활 > 복합쇼핑몰'), isTrue);
      expect(CourseApiService.isLargeShopping('가정,생활 > 상설할인매장 > 신세계아울렛'), isTrue);
      expect(CourseApiService.isLargeShopping('이벤트 > 팝업스토어'), isFalse); // 팝업은 오픈런·줄 서기가 진짜 웨이팅
      expect(CourseApiService.isLargeShopping('음식점 > 한식 > 국수 > 칼국수'), isFalse);
    });
  });

  group('시간 나누기: 식사는 점심·저녁 시간대로', () {
    test('AI 순서(활동 → 카페 → 식사)는 그대로 저녁 17:30', () {
      // 2026-11-25 칸 비중 식사 1.5 · 카페 1 · 활동 1.25 (R1): 맨 뒤 식사가 17:25면 시간대 시작 17:30으로 늦춘다
      expect(_split(15, 4, ['활동', '카페', '식사']), ['15:00', '16:25', '17:30', '19:00']);
    });

    test('편집으로 식사가 가운데 오면 저녁 시간대로 옮김 (스크린샷: 활동 → 식사 → 카페)', () {
      // 원래는 식사 16:00~17:30 → 식사를 17:30으로, 대신 60분으로 줄이고 카페 30분
      expect(_split(15, 4, ['활동', '식사', '카페']), ['15:00', '17:30', '18:30', '19:00']);
    });

    test('점심 시간대: 9시 시작이면 식사를 11시 이후로', () {
      // 2026-11-25 사용 테스트 S01: 뒤의 활동은 50분 아래로 줄이지 않는다 (전에는 12:30~13:00, 30분)
      expect(_split(9, 4, ['카페', '식사', '활동']), ['09:00', '11:00', '12:10', '13:00']);
    });

    test('이미 시간대 안이거나 식사 시간대가 없으면 그대로', () {
      // 칸 비중 식사 1.5 · 카페 1 · 활동 1.25 (2026-11-25, R1)
      expect(_split(18, 4, ['카페', '식사', '활동']), ['18:00', '19:05', '20:40', '22:00']);
      expect(_split(14, 3, ['카페', '식사', '활동']), ['14:00', '14:50', '16:00', '17:00']);
    });

    test('식사가 맨 앞이면 옮기지 않음', () {
      expect(_split(15, 4, ['식사', '카페', '활동'])[0], '15:00');
    });
  });

  group('칸 순서: 식사를 식사 시간대로 (AI가 순서를 잘못 정해도)', () {
    List<String> order(int hour, int hours, List<String> o) => CourseApiService.mealInWindow(
          CourseFlowData(mode: FlowMode.solo)
            ..startTime = TimeOfDay(hour: hour, minute: 0)
            ..durationHours = hours,
          o,
        );

    test('15시 시작인데 식사가 맨 앞이면 뒤로 (스크린샷: 브레이크 타임에 식당을 찾던 문제)', () {
      final o = order(15, 4, ['식사', '카페', '활동']);
      expect(o.first, isNot('식사'));
      final bounds = CourseApiService.splitMinutes(start: 15 * 60, total: 240, kinds: o);
      expect(bounds[o.indexOf('식사')], greaterThanOrEqualTo(17 * 60 + 30));
    });

    test('이미 시간대 안이면 그대로', () {
      expect(order(18, 4, ['식사', '카페', '활동']), ['식사', '카페', '활동']);
      expect(order(12, 3, ['식사', '카페', '활동']), ['식사', '카페', '활동']);
    });

    test('식사 시간대에 걸치지 않는 약속이면 그대로', () {
      expect(order(14, 3, ['식사', '카페', '활동']), ['식사', '카페', '활동']);
    });
  });

  group('칸 순서: 고른 활동이 그 시각에 모두 닫으면 활동을 더 이른 자리로 (2026-12-08 혼자 코스 시험 S16)', () {
    CourseFlowData flow(List<String> activities, {int hour = 17, List<String> slots = const []}) =>
        CourseFlowData(mode: FlowMode.solo)
          ..date = DateTime(2026, 12, 12)
          ..startTime = TimeOfDay(hour: hour, minute: 0)
          ..durationHours = 4
          ..withWhom.add('친구')
          ..activities.addAll(activities)
          ..courseSlots.addAll(slots);

    test('토요일 17시 만들기: 카페 → 식사 → 활동(19:40, 공방 닫음)이면 활동을 맨 앞으로, 식사는 저녁 시간대 그대로', () {
      final data = flow(['만들기']);
      final o = CourseApiService.courseOrder(data, ['카페', '식사', '활동']);
      expect(o.first, '활동');
      expect(CourseApiService.mealFits(data, o), isTrue);
    });

    test('그 시각에 여는 활동(볼링)이면 그대로', () {
      expect(CourseApiService.courseOrder(flow(['볼링']), ['카페', '식사', '활동']), ['카페', '식사', '활동']);
    });

    test('고른 활동 중 하나라도 열면 그대로 (만들기 + 볼링)', () {
      expect(CourseApiService.courseOrder(flow(['만들기', '볼링']), ['카페', '식사', '활동']), ['카페', '식사', '활동']);
    });

    test('코스 구성을 직접 골랐으면 고른 순서 그대로', () {
      expect(
        CourseApiService.courseOrder(flow(['만들기'], slots: ['카페', '식사', '활동']), null),
        ['카페', '식사', '활동'],
      );
    });

    test('앞으로 옮겨도 닫는 시각이면 (19시 시작) 그대로', () {
      expect(CourseApiService.courseOrder(flow(['만들기'], hour: 19), ['식사', '카페', '활동']), ['식사', '카페', '활동']);
    });
  });

  group('밤 늦은 카페 칸 대신 술집 (2026-12-08 혼자 코스 시험 S12: 이태원 금 21시에 연 카페가 없어 카페가 빠졌다)', () {
    CourseFlowData flow({
      int hour = 21,
      int hours = 3,
      List<String> slots = const [],
      List<String> avoid = const [],
      List<String> withWhom = const ['연인'],
      TransportMode mode = TransportMode.walk,
      FlowMode flowMode = FlowMode.solo,
    }) =>
        CourseFlowData(mode: flowMode)
          ..date = DateTime(2026, 12, 11)
          ..startTime = TimeOfDay(hour: hour, minute: 0)
          ..durationHours = hours
          ..withWhom.addAll(withWhom)
          ..avoidFactors.addAll(avoid)
          ..transportMode = mode
          ..courseSlots.addAll(slots);

    KakaoPlace place(String name, String category) => KakaoPlace(
          id: name,
          name: name,
          categoryName: category,
          addressName: '',
          roadAddressName: '',
          phone: '',
          placeUrl: '',
          x: 126.99,
          y: 37.53,
          distance: 0,
        );

    test('금 21시 3시간: 식사 → 카페(22시 넘음) → 활동이면 카페를 빼고 술집을 맨 뒤에', () {
      final data = flow();
      final o = CourseApiService.courseOrder(data, ['식사', '카페', '활동']);
      expect(o, ['식사', '활동', '술집']);
      final notices = CourseApiService.courseNotices(data, chosen: [
        ('식사', place('식당', '음식점 > 아시아음식 > 태국음식')),
        ('술집', place('바', '음식점 > 술집 > 와인바')),
      ]);
      expect(notices, contains('밤 늦게는 연 카페가 적어서 카페 대신 술집을 넣었어요'));
    });

    test('카페 칸이 21시 반 전이면 그대로 (18시 4시간)', () {
      expect(CourseApiService.courseOrder(flow(hour: 18, hours: 4), ['식사', '카페', '활동']), ['식사', '카페', '활동']);
    });

    test('술자리를 피하거나, 아이와 함께거나, 차로 가는 코스면 그대로', () {
      const plan = ['식사', '카페', '활동'];
      expect(CourseApiService.courseOrder(flow(avoid: ['술자리']), plan), plan);
      expect(CourseApiService.courseOrder(flow(withWhom: ['아이와 함께']), plan), plan);
      expect(CourseApiService.courseOrder(flow(mode: TransportMode.car), plan), plan);
    });

    test('코스 구성을 직접 골랐거나 모임 코스면 그대로', () {
      expect(CourseApiService.courseOrder(flow(slots: ['식사', '카페']), null), ['식사', '카페']);
      expect(CourseApiService.courseOrder(flow(flowMode: FlowMode.friends), ['식사', '카페', '활동']), ['식사', '카페', '활동']);
    });
  });

  group('음식 취향 검색어', () {
    test('아시아는 카카오 업종 이름으로 (상호에 "아시아"가 든 곳만 나오지 않게)', () {
      final terms = CourseApiService.foodSearchTerms('아시아');
      expect(terms, contains('아시아음식'));
      expect(terms, contains('베트남음식'));
      expect(terms, isNot(contains('아시아 맛집')));
    });

    test('다른 음식은 "OO 맛집", "OO"', () {
      expect(CourseApiService.foodSearchTerms('한식'), ['한식 맛집', '한식']);
    });

    // 2026-12-08 음식 1·2·3순위: 대표 음식은 1순위 (전에는 직접 적은 음식이 먼저였다). 칩 없이 적기만 했으면 처음 적은 음식
    test('1순위 음식을 먼저 찾는다', () {
      expect(CourseApiService.mainFood(['아시아', '마라탕']), '아시아');
      expect(CourseApiService.mainFood(['마라탕', '한식']), '한식');
      expect(CourseApiService.mainFood(['마라탕', '곱창']), '마라탕');
    });

    test('세부 종류는 그 종류 검색어로 찾고, 같은 갈래의 다른 종류는 맞지 않는다', () {
      expect(CourseApiService.foodSearchTerms('국물요리').first, '국밥');
      KakaoPlace at(String category, String name) => KakaoPlace(
            id: name,
            name: name,
            categoryName: category,
            addressName: '',
            roadAddressName: '',
            phone: '',
            placeUrl: '',
            x: 0,
            y: 0,
            distance: 0,
          );
      expect(CourseApiService.matchesFood(at('음식점 > 한식 > 해장국', '청진옥'), '국물요리'), isTrue);
      expect(CourseApiService.matchesFood(at('음식점 > 한식 > 해물,생선', '고등어 정식'), '국물요리'), isFalse);
    });

    // AI가 실패했을 때 쓰는 기본 검색어. 예전에는 분식·샐러드를 식사 음식으로 세지 않아서
    // [한식, 분식]이면 누른 순서에 따라 한쪽만 찾았다.
    List<String> mealQueries(List<String> foods, {List<String> dislikes = const []}) {
      final data = CourseFlowData(mode: FlowMode.solo)..startTime = const TimeOfDay(hour: 18, minute: 0);
      data.foodTypes.addAll(foods);
      data.dislikedFoods.addAll(dislikes);
      return CourseApiService().defaultQueries('식사', data);
    }

    test('분식·샐러드도 다른 음식과 같이 고르면 음식마다 하나씩 찾는다 (누른 순서와 상관없이)', () {
      expect(mealQueries(['한식', '분식']), ['한식 맛집', '분식 맛집']);
      expect(mealQueries(['분식', '한식']), ['분식 맛집', '한식 맛집']);
      expect(mealQueries(['한식', '샐러드', '분식']), ['한식 맛집', '샐러드 맛집', '분식 맛집']);
      expect(mealQueries(['분식']), ['분식 맛집', '분식', '맛집']);
    });

    test('먹기 싫은 음식(모임 메모)은 찾지 않는다', () {
      expect(mealQueries(['한식', '중식'], dislikes: ['중식']), ['한식 맛집', '한식', '맛집']);
    });
  });

  group('고른 음식·활동은 후보 앞쪽에 하나씩 (AI 검색어가 빠뜨려도)', () {
    KakaoPlace place(String name, String category) => KakaoPlace(
          id: name,
          name: name,
          categoryName: category,
          addressName: '',
          roadAddressName: '',
          phone: '',
          placeUrl: '',
          x: 0,
          y: 0,
          distance: 0,
        );

    test('음식마다 번갈아 세운다: 확인하는 앞의 몇 곳에 둘 다 들어간다', () {
      final ordered = CourseApiService.orderForChoices<String>(
        ['한1', '한2', '한3', '양1', '분1'],
        [(s) => s.startsWith('한'), (s) => s.startsWith('분')],
      );
      // 어느 것에도 맞지 않는 곳(양1)은 뒤로
      expect(ordered, ['한1', '분1', '한2', '한3', '양1']);
    });

    test('반려동물과 함께면 애견동반으로 나온 곳이 먼저, 그 안에서도 음식을 번갈아', () {
      final ordered = CourseApiService.orderForChoices<String>(
        ['한1', '분1', '애견-한', '애견-양'],
        [(s) => s.contains('한'), (s) => s.contains('분')],
        first: (s) => s.startsWith('애견'),
      );
      expect(ordered, ['애견-한', '애견-양', '한1', '분1']);
    });

    test('고른 게 없으면 순서를 바꾸지 않는다', () {
      expect(CourseApiService.orderForChoices<String>(['a', 'b'], const []), ['a', 'b']);
    });

    test('음식점이 고른 음식인지: 카카오 업종·이름 (실측 업종)', () {
      expect(CourseApiService.matchesFood(place('샐러디', '음식점 > 샐러드 > 샐러디'), '샐러드'), isTrue);
      expect(CourseApiService.matchesFood(place('미분당', '음식점 > 아시아음식 > 동남아음식 > 베트남음식'), '아시아'), isTrue);
      expect(CourseApiService.matchesFood(place('고기꾼김춘배', '음식점 > 한식 > 육류,고기 > 삼겹살'), '고기'), isTrue);
      expect(CourseApiService.matchesFood(place('마라공방', '음식점 > 중식'), '마라'), isTrue);
      expect(CourseApiService.matchesFood(place('이름없는파스타', '음식점 > 양식 > 이탈리안'), '한식'), isFalse);
      // 한 글자 음식은 업종 단계 이름이 똑같을 때만 (상호에 섞인 글자로 맞다고 보지 않게)
      expect(CourseApiService.matchesFood(place('바다횟집', '음식점 > 한식 > 해물,생선 > 회'), '회'), isTrue);
      expect(CourseApiService.matchesFood(place('회관식당', '음식점 > 한식'), '회'), isFalse);
    });

    test('장소가 고른 활동인지 (소품샵은 카카오 업종이 인테리어장식판매)', () {
      expect(CourseApiService.matchesActivity(place('오브젝트', '가정,생활 > 생활용품점 > 인테리어장식판매'), '쇼핑'), isTrue);
      expect(CourseApiService.matchesActivity(place('국립현대미술관', '문화,예술 > 미술관'), '전시'), isTrue);
      expect(CourseApiService.matchesActivity(place('레드버튼', '음식점 > 카페 > 테마카페 > 보드게임카페'), '게임·오락'), isTrue);
      expect(CourseApiService.matchesActivity(place('스타벅스', '음식점 > 카페 > 커피전문점 > 스타벅스'), '게임·오락'), isFalse);
    });
  });

  group("'기타'에 직접 적은 말 (누구와·상황)", () {
    test("AI에게는 '기타' 대신 적은 말을 보낸다", () {
      final data = CourseFlowData(mode: FlowMode.solo)
        ..withWhom.addAll(['친구', '기타'])
        ..withWhomNote = ' 동호회 사람들 '
        ..situation = '기타'
        ..situationNote = '부모님 생신';
      expect(data.withWhomLabels, ['친구', '동호회 사람들']);
      expect(data.situationLabel, '부모님 생신');
    });

    test('다른 상황에 덧붙여 적으면 괄호로, 안 적었으면 그대로', () {
      final data = CourseFlowData(mode: FlowMode.solo)
        ..situation = '데이트'
        ..situationNote = '첫 데이트';
      expect(data.situationLabel, '데이트 (첫 데이트)');
      final plain = CourseFlowData(mode: FlowMode.solo)
        ..withWhom.add('기타')
        ..situation = '기타';
      expect(plain.withWhomLabels, ['기타']);
      expect(plain.situationLabel, '기타');
    });

    test('반려동물과 함께인지', () {
      expect((CourseFlowData(mode: FlowMode.solo)..withWhom.add('반려동물과')).withPet, isTrue);
      expect(CourseFlowData(mode: FlowMode.solo).withPet, isFalse);
    });
  });

  group('빠진 칸 안내', () {
    test('걷는 시간 안에 그 시간에 갈 만한 곳이 없어 뺀 칸을 알려 준다 (받침에 맞춰 이/가)', () {
      expect(CourseApiService.missingSlotsNotice(['카페'], 15), '근처(걸어서 15분 안)에 그 시간에 갈 만한 카페가 없어서 빼고 짰어요');
      expect(CourseApiService.missingSlotsNotice(['활동'], 20), contains('활동이 없어서'));
      expect(CourseApiService.missingSlotsNotice(['술집'], 10), contains('술집이 없어서'));
      expect(CourseApiService.missingSlotsNotice(['카페', '활동'], 20), contains('카페·활동이 없어서'));
      expect(CourseApiService.missingSlotsNotice([], 20), isEmpty);
    });
  });

  group('코스 구성: 사용자가 고른 칸과 순서 그대로', () {
    CourseFlowData flow(int hour, List<String> picked) => CourseFlowData(mode: FlowMode.solo)
      ..startTime = TimeOfDay(hour: hour, minute: 0)
      ..durationHours = 4
      ..courseSlots.addAll(picked);

    test('고른 2곳만, 고른 순서로 (AI가 3곳을 줘도)', () {
      expect(
        CourseApiService.courseOrder(flow(18, ['카페', '식사']), ['식사', '카페', '활동']),
        ['카페', '식사'],
      );
    });

    test('안 골랐으면 AI 순서 3곳, 식사는 식사 시간대로', () {
      final o = CourseApiService.courseOrder(flow(15, []), ['식사', '카페', '활동']);
      expect(o.length, 3);
      expect(o.first, isNot('식사'));
    });

    test('AI도 실패하고 안 골랐으면 식사 → 카페 → 활동', () {
      expect(CourseApiService.courseOrder(flow(18, []), null), ['식사', '카페', '활동']);
    });

    test('탐색에서 고른 가게 칸이 1번, 칸 수는 고른 만큼', () {
      expect(
        CourseApiService.courseOrder(flow(18, ['식사', '활동']), null, startSlot: '카페'),
        ['카페', '식사'],
      );
      expect(
        CourseApiService.courseOrder(flow(18, ['식사', '카페']), null, startSlot: '카페'),
        ['카페', '식사'],
      );
    });

    test('술집(2차)을 고르면 그 순서 그대로, 안 고르면 술집은 넣지 않는다', () {
      expect(CourseApiService.courseOrder(flow(18, ['식사', '술집']), ['식사', '카페', '활동']), ['식사', '술집']);
      expect(CourseApiService.courseOrder(flow(18, []), null), isNot(contains('술집')));
    });
  });

  group('술집 칸: 식사 칸과 나눠서', () {
    KakaoPlace place(String category) => KakaoPlace(
          id: category,
          name: category,
          categoryName: category,
          addressName: '',
          roadAddressName: '',
          phone: '',
          placeUrl: '',
          x: 0,
          y: 0,
          distance: 0,
        );

    test('술집은 술집 칸에만, 식사 칸은 음식점만', () {
      final bar = place('음식점 > 술집 > 일본식주점');
      final wine = place('음식점 > 술집 > 와인바');
      final korean = place('음식점 > 한식 > 국밥');
      expect(CourseApiService.fitsSlot(bar, '술집'), isTrue);
      expect(CourseApiService.fitsSlot(wine, '술집'), isTrue);
      expect(CourseApiService.fitsSlot(bar, '식사'), isFalse);
      expect(CourseApiService.fitsSlot(korean, '식사'), isTrue);
      expect(CourseApiService.fitsSlot(korean, '술집'), isFalse);
      expect(CourseApiService.fitsSlot(bar, '활동'), isFalse);
    });

    test('술집은 따로 칸, 디저트는 카페 칸', () {
      expect(CourseApiService.slotOf('술집'), '술집');
      expect(CourseApiService.slotOf('디저트'), '카페');
      expect(CourseApiService.slots, ['식사', '카페', '활동']);
      expect(CourseApiService.allSlots, contains('술집'));
      expect(CourseApiService.maxStops, 3);
    });

    test('카페 종류: 디저트 가게 알아보기', () {
      expect(CourseApiService.isDessertShop('음식점 > 카페 > 디저트카페'), isTrue);
      expect(CourseApiService.isDessertShop('음식점 > 간식 > 제과,베이커리'), isTrue);
      expect(CourseApiService.isDessertShop('음식점 > 카페 > 커피전문점'), isFalse);
    });

    test('저장된 취향의 술자리 피하기는 술집을 고른 약속에서만 빼고 쓴다', () {
      final withBar = CourseFlowData(mode: FlowMode.solo)..courseSlots.addAll(['식사', '술집']);
      withBar.applyPreferences(const UserPreferences(avoidFactors: ['술자리', '시끄러운 곳']));
      expect(withBar.avoidFactors, ['시끄러운 곳']);

      final noBar = CourseFlowData(mode: FlowMode.solo)..courseSlots.addAll(['식사', '카페']);
      noBar.applyPreferences(const UserPreferences(avoidFactors: ['술자리']));
      expect(noBar.avoidFactors, ['술자리']);
    });
  });

  group('장소 사이 걷는 시간 설정 (10·15·20분)', () {
    test('걷는 시간 → 찾는 반경', () {
      expect(CourseApiService.hopMetersFor(20), 1000);
      expect(CourseApiService.hopMetersFor(15), 750);
      expect(CourseApiService.hopMetersFor(10), 500);
    });

    test('1번 장소 반경: 20분과 10분은 예전과 같고, 15분은 그 사이', () {
      expect(CourseApiService.firstRadiiFor(20), [700, 1000, 1500, 2000]);
      expect(CourseApiService.firstRadiiFor(10), [400, 500, 1000]);
      expect(CourseApiService.firstRadiiFor(15), [700, 750, 1500, 2000]);
    });

    test("고른 시간을 지키고, '걷는 거리가 먼 곳'을 피하면 10분 이하", () {
      final data = CourseFlowData(mode: FlowMode.solo)..maxWalkMinutes = 15;
      expect(data.walkLimit, 15);
      data.avoidFactors.add('걷는 거리가 먼 곳');
      expect(data.walkLimit, 10);
      expect((CourseFlowData(mode: FlowMode.solo)..maxWalkMinutes = 10).walkLimit, 10);
      expect(CourseFlowData(mode: FlowMode.solo).walkLimit, 20);
    });
  });
}
