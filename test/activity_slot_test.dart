import 'package:course_app/models/models.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/place_info_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-11-25 활동 칸 다시 짜기 (사용자 의견 "활동이 동네 공원뿐") + 다양한 시나리오 시험에서 찾은 문제 (네트워크 없이)
void main() {
  CourseFlowData flow({
    int hour = 18,
    int minute = 0,
    int hours = 4,
    List<String> slots = const [],
    List<String> who = const [],
    String? situation,
    List<String> activities = const [],
    FlowMode mode = FlowMode.solo,
  }) =>
      CourseFlowData(mode: mode)
        ..date = DateTime(2026, 11, 25)
        ..startTime = TimeOfDay(hour: hour, minute: minute)
        ..durationHours = hours
        ..courseSlots.addAll(slots)
        ..withWhom.addAll(who)
        ..situation = situation
        ..activities.addAll(activities);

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

  final park = place('학동근린공원', '여행 > 공원 > 도시근린공원');
  final street = place('신사동가로수길', '여행 > 관광,명소 > 테마거리');
  final cinema = place('CGV 영등포', '문화,예술 > 영화,영상 > 영화관 > CGV');
  final karaoke = place('피플노래마당', '가정,생활 > 노래방');
  final bowling = place('스매싱볼 사당점', '스포츠,레저 > 볼링 > 볼링장');
  final escape = place('더파인더 방탈출', '가정,생활 > 여가시설 > 방탈출카페');

  group('시간대: 낮 / 저녁(17:30~) / 밤(21:00~)', () {
    test('활동 시각으로 나눈다', () {
      expect(CourseApiService.activityBand(DateTime(2026, 11, 25, 13)), 0);
      expect(CourseApiService.activityBand(DateTime(2026, 11, 25, 17, 29)), 0);
      expect(CourseApiService.activityBand(DateTime(2026, 11, 25, 17, 30)), 1);
      expect(CourseApiService.activityBand(DateTime(2026, 11, 25, 20, 59)), 1);
      expect(CourseApiService.activityBand(DateTime(2026, 11, 25, 21)), 2);
      expect(CourseApiService.activityBand(DateTime(2026, 11, 26, 2)), 2);
    });
  });

  group('검색어: 누구와 × 시간대, 쓸모없는 말은 빼고', () {
    test("낮 연인은 전시·공방·방탈출·이름난 거리(가볼만한곳), '공원'은 산책을 고를 때만", () {
      final q = CourseApiService().defaultQueries('활동', flow(hour: 13, slots: ['활동', '식사', '카페'], who: ['연인']));
      // '전시회'보다 '전시'가 카카오 결과가 많다 (조사: 1km 안 중앙값 1곳 → 22곳)
      expect(q, containsAll(['가볼만한곳', '전시', '반지공방', '방탈출']));
      expect(q, isNot(contains('전시회')));
      expect(q, isNot(contains('공원')));
      expect(q, isNot(contains('야경')));
      final nature = CourseApiService().defaultQueries(
        '활동',
        // 2026-12-03: 분위기 '자연 친화적'은 없앴다 (산책을 고르거나 반려동물과 함께일 때 공원)
        flow(hour: 13, slots: ['활동', '식사', '카페'], who: ['연인'], activities: ['산책']),
      );
      expect(nature, contains('공원'));
    });

    test('저녁 친구는 놀거리, 밤에는 늦게까지 여는 곳', () {
      final evening = CourseApiService().defaultQueries('활동', flow(hour: 18, slots: ['활동', '식사'], who: ['친구']));
      expect(evening, containsAll(['방탈출', '보드게임카페', '볼링장']));
      final night = CourseApiService().defaultQueries('활동', flow(hour: 21, hours: 2, slots: ['활동', '카페'], who: ['친구']));
      expect(night, contains('볼링장'));
      expect(night.any((q) => q.contains('전시') || q.contains('공방')), isFalse);
    });

    test('부모님·비즈니스 미팅에는 방탈출·노래방·볼링 검색어를 쓰지 않는다 (고른 활동이면 쓴다)', () {
      final parents = CourseApiService().defaultQueries(
        '활동',
        flow(hour: 18, slots: ['활동', '식사'], who: ['부모님'], situation: '생일'),
      );
      expect(parents.any((q) => ['방탈출', '노래방', '보드게임카페', '오락실'].contains(q)), isFalse);
      expect(parents, contains('가볼만한곳'));
      final business = CourseApiService().defaultQueries(
        '활동',
        flow(hour: 18, slots: ['활동', '식사'], who: ['비즈니스 미팅'], situation: '활동적인 날'),
      );
      expect(business.any((q) => ['방탈출', '볼링장', '노래방', '오락실'].contains(q)), isFalse);
      final games = CourseApiService().defaultQueries(
        '활동',
        flow(hour: 18, slots: ['활동', '식사'], who: ['부모님'], activities: ['게임·오락']),
      );
      expect(games, contains('보드게임카페'));
    });

    test('영화관은 영화 한 편 볼 시간이 있을 때만 검색한다', () {
      // 3시간에 세 곳이면 활동이 짧다 → 영화관 빼기, 영화를 골랐으면 활동 칸을 길게 잡아서 넣는다
      final short = CourseApiService().defaultQueries('활동', flow(hour: 18, hours: 3, slots: ['식사', '활동', '카페'], who: ['가족']));
      expect(short, isNot(contains('영화관')));
      final movie = CourseApiService().defaultQueries(
        '활동',
        flow(hour: 18, hours: 4, slots: ['식사', '활동', '카페'], activities: ['영화']),
      );
      expect(movie, contains('영화관'));
    });

    test('모임(친구들과 함께)은 누구와가 없어도 친구로 본다', () {
      final q = CourseApiService().defaultQueries('활동', flow(hour: 18, slots: ['활동', '식사'], mode: FlowMode.friends));
      expect(q, containsAll(['방탈출', '보드게임카페']));
    });
  });

  group('누구와에 맞지 않는 활동은 뺀다', () {
    test('부모님과 노래방·방탈출, 비즈니스 미팅과 볼링, 반려동물과 영화관은 맞지 않는다', () {
      expect(CourseApiService.activityUnfitFor(karaoke, flow(who: ['부모님'])), isTrue);
      expect(CourseApiService.activityUnfitFor(escape, flow(who: ['부모님'])), isTrue);
      expect(CourseApiService.activityUnfitFor(bowling, flow(who: ['비즈니스 미팅'])), isTrue);
      expect(CourseApiService.activityUnfitFor(cinema, flow(who: ['반려동물과'])), isTrue);
      // 활동 시험 a4: 반려동물과 20:55에 보드게임카페
      expect(
        CourseApiService.activityUnfitFor(
          place('히어로보드게임카페 성수점', '가정,생활 > 여가시설 > 보드카페 > 히어로보드게임카페'),
          flow(who: ['반려동물과']),
        ),
        isTrue,
      );
      expect(CourseApiService.activityUnfitFor(place('경희궁', '여행 > 관광,명소 > 문화유적 > 고궁,궁'), flow(who: ['반려동물과'])), isTrue);
    });

    test('친구·연인에게는 괜찮고, 고른 활동이면 부모님과도 괜찮다', () {
      expect(CourseApiService.activityUnfitFor(escape, flow(who: ['친구'])), isFalse);
      expect(CourseApiService.activityUnfitFor(karaoke, flow(who: ['연인'])), isFalse);
      expect(CourseApiService.activityUnfitFor(street, flow(who: ['부모님'])), isFalse);
      expect(CourseApiService.activityUnfitFor(escape, flow(who: ['부모님'], activities: ['게임·오락'])), isFalse);
    });
  });

  group('매력 점수 (0 괜찮음 … 3 맨 뒤)', () {
    int appeal(KakaoPlace p, {int? reviews, CourseFlowData? data, DateTime? at, int stay = 60}) =>
        CourseApiService.activityAppealPenalty(p, reviews: reviews, data: data ?? flow(), at: at, stayMinutes: stay);
    final night = DateTime(2026, 11, 25, 20, 25);

    test("카카오 '도시근린공원'도 작은 동네 공원으로 본다 (확인 전에는 맨 뒤)", () {
      expect(appeal(park), 3);
      expect(appeal(park, reviews: 1500), 0);
    });

    test('이름난 거리는 놀거리·전시보다 한 단계 뒤 (산책을 골랐으면 0)', () {
      expect(appeal(street), 1);
      expect(appeal(street, data: flow(activities: ['산책'])), 0);
      expect(appeal(escape), 0);
    });

    test('밤 10시가 넘으면 이름난 거리도 한 단계 더 뒤 (2026-12-08 S12: 금요일 22:40 이태원에 경리단길, 가게가 대부분 닫는다)', () {
      final late = DateTime(2026, 12, 11, 22, 40);
      expect(appeal(street, at: night), 1);
      expect(appeal(street, at: late), 2);
      expect(appeal(street, at: late, data: flow(activities: ['산책'])), 1);
      expect(appeal(escape, at: late), 0);
    });

    test('저녁 7시가 넘으면 이름난 곳이 아닌 공원은 뒤로 (산책을 바라면 한 단계 덜)', () {
      final normalPark = place('보라매공원', '여행 > 공원');
      expect(appeal(normalPark, reviews: 500), 0);
      expect(appeal(normalPark, reviews: 500, at: night), 2);
      expect(appeal(park, reviews: 500, at: night), 3);
      expect(appeal(park, reviews: 500, at: night, data: flow(activities: ['산책'])), 2);
      expect(appeal(place('석촌호수', '여행 > 관광,명소 > 호수'), reviews: 20000, at: night), 0);
      // 업종 단계가 '수목원,식물원'으로 붙어 있어도 자연으로 본다 (시나리오 시험: 22시 한강진에 한국숲정원)
      expect(appeal(place('한국숲정원', '여행 > 관광,명소 > 수목원,식물원'), reviews: 80, at: night), 3);
      // 밤의 이름나지 않은 문화유적도 한 단계 뒤로 (낮에는 괜찮다)
      final fortress = place('풍납동토성', '여행 > 관광,명소 > 문화유적 > 산성,성곽');
      expect(appeal(fortress, reviews: 344, at: night), 2);
      expect(appeal(fortress, reviews: 344, at: DateTime(2026, 11, 25, 14)), 0);
    });

    test('작은 유적(리뷰 적음·옛 터)은 낮에도 뒤로, 궁은 괜찮다', () {
      final day = DateTime(2026, 11, 25, 13);
      expect(appeal(place('망원정 터', '여행 > 관광,명소 > 문화유적'), reviews: 50, at: day), 3);
      expect(appeal(place('어느동 유적', '여행 > 관광,명소 > 문화유적'), reviews: 11, at: day), 2);
      expect(appeal(place('창경궁', '여행 > 관광,명소 > 문화유적 > 고궁,궁'), reviews: 200, at: day), 0);
      // 보호수 한 그루는 아예 뺀다
      expect(CourseApiService.isActivityNoise(place('화양동느티나무', '여행 > 관광,명소 > 문화유적')), isTrue);
    });

    test('영화관은 머무는 시간이 영화 한 편에 모자라면 맨 뒤, 공연장은 공연 시각·표를 알 수 없어서 늘 맨 뒤', () {
      expect(appeal(cinema, stay: 50), 3);
      expect(appeal(cinema, stay: 120), 1);
      expect(appeal(cinema, stay: 120, data: flow(activities: ['영화'])), 0);
      expect(appeal(place('예스24스테이지', '문화,예술 > 문화시설 > 공연장,연극극장'), stay: 120), 3);
    });

    test('카페거리는 두 단계, 서점·공방은 한 단계 뒤로 (고른 활동이면 0), 체육시설은 맨 뒤, 이름난 곳은 무엇이든 0', () {
      expect(appeal(place('성수동카페거리', '여행 > 관광,명소 > 테마거리 > 카페거리')), 2);
      expect(appeal(place('동양서림', '문화,예술 > 도서 > 서점')), 1);
      expect(appeal(place('동양서림', '문화,예술 > 도서 > 서점'), data: flow(activities: ['독서'])), 0);
      expect(appeal(place('구민체육센터', '스포츠,레저 > 체육시설')), 3);
      expect(appeal(place('구민체육센터', '스포츠,레저 > 체육시설'), reviews: 4000), 0);
    });
  });

  group('영화를 고르면 활동 칸을 길게', () {
    test('4시간 세 곳이면 활동이 110분 이상', () {
      final b = CourseApiService.splitMinutes(
        start: 12 * 60,
        total: 240,
        kinds: ['식사', '활동', '카페'],
        minActivity: CourseApiService.longActivityMinutes,
      );
      expect(b[2] - b[1], greaterThanOrEqualTo(110));
      expect(b.last, 16 * 60);
    });

    test('영화 한 편이 안 들어가면 늘리지 않는다 (3시간 세 곳, 2시간 두 곳: 다른 칸만 줄어든다)', () {
      final three = CourseApiService.splitMinutes(
        start: 18 * 60,
        total: 180,
        kinds: ['식사', '활동', '카페'],
        minActivity: CourseApiService.longActivityMinutes,
      );
      expect(three, CourseApiService.splitMinutes(start: 18 * 60, total: 180, kinds: ['식사', '활동', '카페']));
      // 활동 시험 S13: 2시간 활동 → 식사에서 식사가 45분이 됐다
      final two = CourseApiService.splitMinutes(
        start: 15 * 60,
        total: 120,
        kinds: ['활동', '식사'],
        minActivity: CourseApiService.longActivityMinutes,
      );
      expect(two[2] - two[1], greaterThanOrEqualTo(60));
    });

    test('3시간 두 곳(식사 → 활동)이면 영화가 들어간다', () {
      final b = CourseApiService.splitMinutes(
        start: 18 * 60,
        total: 180,
        kinds: ['식사', '활동'],
        minActivity: CourseApiService.longActivityMinutes,
      );
      expect(b[2] - b[1], greaterThanOrEqualTo(110));
      expect(b[1] - b[0], greaterThanOrEqualTo(45));
    });

    test('칸 비중: 식사 1.5 · 카페 1 · 활동 1.25 (3시간이면 활동 1시간)', () {
      final b = CourseApiService.splitMinutes(start: 18 * 60, total: 180, kinds: ['식사', '카페', '활동']);
      expect(b[3] - b[2], 60);
      expect(b[2] - b[1], lessThan(b[1] - b[0]));
    });

    test('점심을 당기려고 활동을 50분 아래로 줄이지 않는다 (S01: 13:00~13:30 소품샵)', () {
      final b = CourseApiService.splitMinutes(start: 13 * 60, total: 240, kinds: ['활동', '식사', '카페']);
      expect(b[1] - b[0], 50);
    });

    test('영화관·공연장·놀이공원 알아보기', () {
      expect(CourseApiService.isLongActivity(cinema), isTrue);
      expect(CourseApiService.isLongActivity(place('더숲아트시네마', '문화,예술 > 영화,영상 > 영화관')), isTrue);
      expect(CourseApiService.isLongActivity(place('롯데월드 어드벤처', '여행 > 관광,명소 > 테마파크')), isTrue);
      // 카카오 '테마파크'지만 공원처럼 둘러보는 곳
      expect(CourseApiService.isLongActivity(place('서울어린이대공원', '여행 > 관광,명소 > 테마파크')), isFalse);
      expect(CourseApiService.isLongActivity(street), isFalse);
    });
  });

  group('같은 가게 판단: 같은 건물이면 이름이 들어 있기만 해도', () {
    test('카카오 "카페마메" = Google "마메" (같은 주소, 3m)', () {
      expect(
        PlaceInfoService.isSamePlace(
          '카페마메',
          '마메',
          meters: 3,
          kakaoAddress: '서울 강북구 덕릉로 134',
          googleAddress: '서울특별시 강북구 덕릉로 134 2층 마메',
        ),
        isTrue,
      );
    });

    test('주소가 다르고 30m보다 멀면 이름이 들어 있어도 다른 곳', () {
      expect(
        PlaceInfoService.isSamePlace(
          '카페마메',
          '마메',
          meters: 80,
          kakaoAddress: '서울 강북구 덕릉로 134',
          googleAddress: '서울특별시 강북구 덕릉로 150',
        ),
        isFalse,
      );
    });
  });

  group('활동 점수는 리뷰 수를 더 크게 본다', () {
    test('리뷰 4개 평점 5.0 갤러리보다 리뷰 2,000개 평점 4.4 명소가 앞', () {
      final tiny = PlaceInfoService.activityScore(rating: 5.0, reviews: 4, recentPosts: 1);
      final famous = PlaceInfoService.activityScore(rating: 4.4, reviews: 2000, recentPosts: 10);
      expect(famous, greaterThan(tiny));
    });
  });

  group('작은 동네 공원 알아보기', () {
    test("카카오 '도시근린공원'과 이름이 ○○어린이공원·○○소공원인 곳", () {
      expect(CourseApiService.isSmallPark(park), isTrue);
      expect(CourseApiService.isSmallPark(place('문래근린공원', '여행 > 공원 > 도시근린공원')), isTrue);
      expect(CourseApiService.isSmallPark(place('바람산어린이공원', '여행 > 공원')), isTrue);
      expect(CourseApiService.isSmallPark(place('경의선숲길', '여행 > 공원')), isFalse);
      expect(CourseApiService.isSmallPark(street), isFalse);
    });

    // 2026-12-08: 카카오는 서울숲·여의도공원·보라매공원도 '도시근린공원'이라 '한강·큰 공원'을 고른 사람에게 서울숲이 안 맞는 곳이 됐다
    test('궁·큰 공원 표에 있는 곳과 Google 리뷰 1,000개 넘는 공원은 큰 공원', () {
      expect(CourseApiService.isSmallPark(place('서울숲', '여행 > 공원 > 도시근린공원')), isFalse);
      expect(CourseApiService.isSmallPark(place('여의도공원', '여행 > 공원 > 도시근린공원')), isFalse);
      expect(CourseApiService.isSmallPark(place('보라매공원', '여행 > 공원 > 도시근린공원')), isTrue, reason: '확인 전에는 모른다');
      expect(CourseApiService.isSmallPark(place('보라매공원', '여행 > 공원 > 도시근린공원'), reviews: 12000), isFalse);
      expect(CourseApiService.isSmallPark(place('문래근린공원', '여행 > 공원 > 도시근린공원'), reviews: 120), isTrue);
    });
  });

  group('영업시간이 없는 곳은 밤에 영업시간을 몰라도 빼지 않는다', () {
    test('공원·거리·하천과 멀티플렉스 영화관은 괜찮고, 가게는 안 된다', () {
      expect(CourseApiService.hoursNotNeeded(park), isTrue);
      expect(CourseApiService.hoursNotNeeded(street), isTrue);
      expect(CourseApiService.hoursNotNeeded(place('당현천', '여행 > 관광,명소 > 하천')), isTrue);
      expect(CourseApiService.hoursNotNeeded(place('롯데시네마 노원', '문화,예술 > 영화,영상 > 영화관 > 롯데시네마')), isTrue);
      expect(CourseApiService.hoursNotNeeded(escape), isFalse);
      expect(CourseApiService.hoursNotNeeded(place('카페마메', '음식점 > 카페')), isFalse);
    });
  });

  group('영화를 골랐는데 시간이 모자라면 알린다', () {
    test('활동 칸이 영화 한 편보다 짧아 다른 곳을 넣었으면 안내, 영화관을 넣었으면 안내 없음', () {
      final data = flow(activities: ['영화']);
      final tower = place('서울스카이', '여행 > 관광,명소 > 전망대');
      final short = CourseApiService.courseNotices(data, chosen: [('활동', tower)], activityStay: 75);
      expect(short.any((n) => n.contains('영화') && n.contains('2시간')), isTrue);
      final long = CourseApiService.courseNotices(data, chosen: [('활동', cinema)], activityStay: 115);
      expect(long.any((n) => n.contains('2시간')), isFalse);
    });
  });

  group('예산에 맞는 곳이 없어 예산을 넘는 곳을 넣으면 알린다 (S29·S27)', () {
    test('확인한 정보에 표시가 있으면 안내 한 줄', () {
      final meal = place('을지타이', '음식점 > 아시아음식 > 태국음식');
      final notices = CourseApiService.courseNotices(
        flow(),
        chosen: [('식사', meal)],
        checkedInfo: (p) => '평점 4.4(300) · ${CourseApiService.overBudgetLabel}',
      );
      expect(notices.any((n) => n.contains('예산') && n.contains('식사')), isTrue);
    });
  });
}
