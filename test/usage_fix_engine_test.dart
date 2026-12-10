import 'package:course_app/models/models.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:course_app/services/blog_activity_service.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/course_title.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/place_info_service.dart';
import 'package:course_app/models/group.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-11-25 사용 테스트(reports/코스 짜기 사용 테스트 2026-11-25.md)에서 찾은 엔진 문제 (네트워크 없이)
void main() {
  CourseFlowData flow({
    int hour = 18,
    int minute = 0,
    int hours = 4,
    List<String> slots = const [],
    List<String> who = const [],
    String? situation,
    List<String> activities = const [],
    List<String> avoid = const [],
    FlowMode mode = FlowMode.solo,
  }) =>
      CourseFlowData(mode: mode)
        ..date = DateTime(2026, 11, 25)
        ..startTime = TimeOfDay(hour: hour, minute: minute)
        ..durationHours = hours
        ..courseSlots.addAll(slots)
        ..withWhom.addAll(who)
        ..situation = situation
        ..activities.addAll(activities)
        ..avoidFactors.addAll(avoid);

  KakaoPlace place(String name, String category, {String id = ''}) => KakaoPlace(
        id: id.isEmpty ? name : id,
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

  group('S5. 영업 확인은 실제로 머무는 시간으로', () {
    test('칸 길이를 분으로 (자정을 넘겨도, 모르면 60분)', () {
      expect(CourseApiService.stayMinutesOf('21:00 ~ 22:10'), 70);
      expect(CourseApiService.stayMinutesOf('23:30 ~ 00:40'), 70);
      expect(CourseApiService.stayMinutesOf(''), 60);
      expect(CourseApiService.stayMinutesOf('18:00 ~ 22:00'), 150);
    });
  });

  group('S2. 영업시간을 모르는 곳은 이른 아침·밤 칸에 넣지 않는다', () {
    test('활동: 11시 전 시작이나 20시를 넘기면 위험', () {
      expect(PlaceInfoService.riskyWithoutHours('활동', DateTime(2026, 11, 28, 10), 60), isTrue);
      expect(PlaceInfoService.riskyWithoutHours('활동', DateTime(2026, 11, 25, 19, 30), 60), isTrue);
      expect(PlaceInfoService.riskyWithoutHours('활동', DateTime(2026, 11, 28, 14), 60), isFalse);
    });

    test('식사·카페: 21:30을 넘기면 위험, 저녁 식사는 괜찮다', () {
      expect(PlaceInfoService.riskyWithoutHours('식사', DateTime(2026, 11, 25, 21), 70), isTrue);
      expect(PlaceInfoService.riskyWithoutHours('카페', DateTime(2026, 11, 25, 20, 30), 90), isTrue);
      expect(PlaceInfoService.riskyWithoutHours('식사', DateTime(2026, 11, 25, 18), 90), isFalse);
    });

    test('술집: 저녁·밤은 괜찮고 낮이나 새벽 2시를 넘기면 위험', () {
      expect(PlaceInfoService.riskyWithoutHours('술집', DateTime(2026, 11, 27, 22, 30), 90), isFalse);
      expect(PlaceInfoService.riskyWithoutHours('술집', DateTime(2026, 11, 27, 15), 60), isTrue);
      expect(PlaceInfoService.riskyWithoutHours('술집', DateTime(2026, 11, 28, 1, 30), 60), isTrue);
    });

    test('영업시간을 아는지: Google 정보가 없거나 영업시간이 비면 모름', () {
      expect(PlaceInfoService.hoursKnown(null), isFalse);
    });
  });

  group('S1. "Google에 없음" 저장', () {
    test('예전 방식(빈 문자열)의 "없음"은 버리고, 새 표시는 3일만', () {
      final now = DateTime(2026, 11, 25, 12);
      int ago(int days) => now.subtract(Duration(days: days)).millisecondsSinceEpoch;
      final raw = '{"old":["",${ago(1)}],"new":["${PlaceInfoService.notFoundMark}",${ago(1)}],'
          '"stale":["${PlaceInfoService.notFoundMark}",${ago(5)}],"found":["ChIJx",${ago(10)}]}';
      final parsed = PlaceInfoService.parseSavedIds(raw, now: now);
      expect(parsed.ids.containsKey('old'), isFalse);
      expect(parsed.ids['new'], '');
      expect(parsed.ids.containsKey('stale'), isFalse);
      expect(parsed.ids['found'], 'ChIJx');
    });

    test('블로그 글은 제목에 이름이 있거나 미리보기에 두 번 이상 나와야 그 가게 글', () {
      const end = BlogActivityService.titleEnd;
      // 다른 가게 후기에 이름만 한 번 지나간 글 (실측: 고집132 후기의 "서울숲, 뚝섬미술관…")
      expect(BlogActivityService.mentions('뚝섬역 고기집 후기$end도보 10분 안에 서울숲, 뚝섬미술관이 있어요', '뚝섬미술관'), isFalse);
      expect(BlogActivityService.mentions('뚝섬미술관 전시 후기$end좋았어요', '뚝섬미술관'), isTrue);
      expect(BlogActivityService.mentions('주말 나들이$end뚝섬미술관 갔다가 뚝섬미술관 카페까지', '뚝섬미술관'), isTrue);
      // 제목 구분이 없는 예전 형식은 전체를 제목처럼
      expect(BlogActivityService.mentions('뚝섬미술관 다녀옴', '뚝섬미술관'), isTrue);
    });
  });

  group('S3. 저녁 전시·밤 팝업은 활동 검색어에서 뺀다', () {
    test('전시·공방은 17:30부터, 팝업·소품샵은 20시부터 닫은 것으로', () {
      final evening = DateTime(2026, 11, 25, 19, 30);
      expect(CourseApiService.activityQueryClosedAt('미술관 전시', evening), isTrue);
      expect(CourseApiService.activityQueryClosedAt('전시회', DateTime(2026, 11, 25, 15)), isFalse);
      expect(CourseApiService.activityQueryClosedAt('팝업스토어', evening), isFalse);
      expect(CourseApiService.activityQueryClosedAt('팝업스토어', DateTime(2026, 11, 25, 20, 30)), isTrue);
      expect(CourseApiService.activityQueryClosedAt('보드게임카페', DateTime(2026, 11, 25, 22)), isFalse);
    });

    test('19:30 활동이면 기본 검색어에 전시회가 없고 밤에 할 것이 있다', () {
      final queries = CourseApiService().defaultQueries('활동', flow(hour: 18, hours: 4, activities: ['전시', '야경']));
      expect(queries.any((q) => q.contains('전시') || q.contains('미술관')), isFalse);
      // 야경은 '야경'(카카오 결과 없음) 대신 전망대·이름난 명소로 찾는다 (2026-11-25)
      expect(queries, containsAll(['전망대', '가볼만한곳']));
      expect(queries, isNot(contains('야경')));
    });

    test('고른 전시가 그 시간에 닫으면 안내한다', () {
      final notices = CourseApiService.courseNotices(
        flow(activities: ['전시']),
        chosen: [('활동', place('보드게임카페 홍대', '가정,생활 > 여가시설 > 보드카페'))],
        activityAt: DateTime(2026, 11, 25, 19, 30),
      );
      expect(notices.any((n) => n.contains('전시') && n.contains('닫아서')), isTrue);
    });
  });

  group('S3·G6. 활동 칸에 북카페·만화카페 같은 카페는 넣지 않는다', () {
    test('보드게임·방탈출 테마카페는 활동, 북카페·만화카페·갤러리카페는 아님', () {
      expect(CourseApiService.fitsSlot(place('보드', '음식점 > 카페 > 테마카페 > 보드카페'), '활동'), isTrue);
      expect(CourseApiService.fitsSlot(place('방탈출', '음식점 > 카페 > 테마카페 > 방탈출카페'), '활동'), isTrue);
      expect(CourseApiService.fitsSlot(place('카페데코믹스', '음식점 > 카페 > 테마카페 > 북카페'), '활동'), isFalse);
      expect(CourseApiService.fitsSlot(place('대림창고', '음식점 > 카페 > 테마카페 > 갤러리카페'), '활동'), isFalse);
    });

    test('독서를 고르면 북카페는 활동으로 괜찮다', () {
      expect(
        CourseApiService.fitsSlot(place('북카페', '음식점 > 카페 > 테마카페 > 북카페'), '활동', allowReadingCafe: true),
        isTrue,
      );
    });
  });

  group('S7. 2시간 이하 약속은 2곳', () {
    test('코스 구성을 안 골랐으면 2시간은 2곳, 3시간부터 3곳', () {
      expect(CourseApiService.defaultStopCount(flow(hours: 2)), 2);
      expect(CourseApiService.defaultStopCount(flow(hours: 3)), 3);
    });

    test('2곳이면 식사 시간대에 걸치면 식사 → 카페, 아니면 카페 → 활동', () {
      expect(CourseApiService.defaultSlotsFor(flow(hour: 12, hours: 2)), ['식사', '카페']);
      expect(CourseApiService.defaultSlotsFor(flow(hour: 15, hours: 2)), ['카페', '활동']);
      expect(CourseApiService.courseOrder(flow(hour: 12, hours: 2), null), ['식사', '카페']);
    });
  });

  group('S4·S6. 바란 것과 다르게 들어간 곳은 알려 준다', () {
    test('다시 추천에서 같은 곳이 다시 들어가면 알린다', () {
      final museum = place('뚝섬미술관', '문화,예술 > 문화시설 > 미술관', id: '702509231');
      final notices = CourseApiService.courseNotices(
        flow(),
        chosen: [('활동', museum)],
        seen: {'702509231'},
      );
      expect(notices.first, contains('활동은 근처에 다른 곳이 없어서 같은 곳을 다시'));
    });

    test('웨이팅을 피하는데 웨이팅 후기 많은 곳이 들어가면 알린다', () {
      final busy = place('누메로도스', '음식점 > 양식 > 이탈리안');
      final notices = CourseApiService.courseNotices(
        flow(avoid: ['웨이팅이 긴 곳']),
        chosen: [('식사', busy)],
        checkedInfo: (_) => '평점 4.3(412) · ${CourseApiService.busyLabel}',
      );
      expect(notices.single, contains('웨이팅 후기가 많은 누메로도스가'));
    });
  });

  group('G1. AI가 id 대신 가게 이름으로 답해도 맞춘다', () {
    final shortlist = [
      AiCandidate(id: 'p10', place: place('짱오락실 홍대점', '가정,생활 > 여가시설 > 오락실'), meters: 100),
      AiCandidate(id: 'p14', place: place('극동갤러리', '문화,예술 > 문화시설 > 미술관'), meters: 200),
    ];

    test('id, 같은 이름, 비슷한 이름', () {
      expect(CourseApiService.matchPick(shortlist, 'p10')?.place.name, '짱오락실 홍대점');
      expect(CourseApiService.matchPick(shortlist, '극동갤러리')?.place.name, '극동갤러리');
      expect(CourseApiService.matchPick(shortlist, '짱오락실')?.place.name, '짱오락실 홍대점');
    });

    test('없는 id·엉뚱한 말은 null', () {
      expect(CourseApiService.matchPick(shortlist, 'p9'), isNull);
      expect(CourseApiService.matchPick(shortlist, '전시'), isNull);
      expect(CourseApiService.matchPick(shortlist, ''), isNull);
    });
  });

  group('G6. 채팅 수정 검색어', () {
    test('동네·역 이름을 지운다', () {
      final data = flow()..meetingLocation = const SelectedLocation(displayName: '합정역 2호선', address: '', x: 0, y: 0);
      expect(stripAreaNames('홍대 조용한 전시', data), '조용한 전시');
      expect(stripAreaNames('합정 소규모 갤러리', data), '소규모 갤러리');
      expect(stripAreaNames('성수역 루프탑 카페', data), '루프탑 카페');
      expect(stripAreaNames('보드게임카페', data), '보드게임카페');
      // 다 지워지면 원래 말 (가게 이름일 수 있다)
      expect(stripAreaNames('홍대 합정', data), '홍대 합정');
    });

    test('못 찾으면 끝 낱말로 다시', () {
      expect(CourseApiService.headQueries(['홍대 조용한 전시', '합정 소규모 갤러리', '보드게임카페']), ['전시', '갤러리']);
    });
  });

  group('G4. 못 먹는 음식이 많이 쓰이는 업종', () {
    test('유제품 → 케이크·디저트 가게, 상관없는 곳은 null', () {
      expect(CourseApiService.dietarySoftConflict('음식점 > 카페 > 테마카페 > 디저트카페', ['유제품']), '유제품');
      expect(CourseApiService.dietarySoftConflict('음식점 > 일식 > 일본식라면', ['유제품']), isNull);
      expect(CourseApiService.dietarySoftConflict('음식점 > 카페', const []), isNull);
    });
  });

  group('활동 매력: 작은 동네 공원은 뒤로', () {
    test('리뷰 적은 어린이공원·근린공원은 뒤로, 이름난 큰 공원은 그대로', () {
      final data = flow();
      expect(
        CourseApiService.activityAppealPenalty(place('소나무어린이공원', '여행 > 공원 > 어린이공원'), reviews: 3, data: data),
        3,
      );
      expect(
        CourseApiService.activityAppealPenalty(place('서울숲', '여행 > 공원 > 도시근린공원'), reviews: 30000, data: data),
        0,
      );
      expect(
        CourseApiService.activityAppealPenalty(place('방탈출 카페', '가정,생활 > 여가시설 > 방탈출카페'), reviews: 50, data: data),
        0,
      );
    });

    test('산책·자연을 고른 사람은 한 단계 덜 뒤로', () {
      expect(
        CourseApiService.activityAppealPenalty(
          place('작은근린공원', '여행 > 공원 > 근린공원'),
          reviews: 10,
          data: flow(activities: ['산책']),
        ),
        2,
      );
    });
  });

  group('G3. 모임 취향 합치기: 사람마다 하나씩은 들어간다', () {
    GroupSurveyAnswer answer(String id, List<String> foods) =>
        GroupSurveyAnswer(userId: id, preferences: UserPreferences(foodTypes: foods), note: '');

    test('음식을 둘 고른 사람의 음식도 빠지지 않는다 (실측: 준호 한식·중식이 통째로 빠짐)', () {
      final minji = answer('minji', ['일식', '양식']); // 주인공 (2점)
      final sojung = answer('sojung', ['분식']);
      final junho = answer('junho', ['한식', '중식']);
      final people = [minji, sojung, junho];
      final scores = {'일식': 1.0, '양식': 1.0, '분식': 1.0, '한식': 0.5, '중식': 0.5};
      final top = GroupRecommendService.fairTop(people, scores, (a) => a.preferences.foodTypes, count: 3);
      expect(top, ['일식', '분식', '한식']);
    });
  });

  group('G9. 2명 모임의 술자리 안내는 누군지 드러나지 않게', () {
    test('2명이면 이유 없이, 3명 이상이면 지금처럼', () {
      final two = ['식사', '술집'];
      expect(GroupRecommendService.replaceBarSlot(two, ['술자리'], people: 2), '이번 코스는 술집 대신 카페로 짰어요');
      final three = ['식사', '술집'];
      expect(GroupRecommendService.replaceBarSlot(three, ['술자리']), contains('피하고 싶은 친구가 있어서'));
    });
  });

  group('G4·G5. 모임 후보 주의', () {
    test('시끄러운 곳·못 먹는 음식과 부딪히면 알린다 (누군지는 밝히지 않음)', () {
      final cautions = GroupRecommendService.cautionsFor(
        [
          ('카페', place('베니케이크', '음식점 > 카페 > 테마카페 > 디저트카페'), ''),
          ('활동', place('짱오락실 홍대점', '가정,생활 > 여가시설 > 오락실 > 짱오락실'), ''),
        ],
        const [
          MemberTaste(avoid: ['시끄러운 곳']),
          MemberTaste(dietary: ['유제품']),
        ],
      );
      expect(cautions.any((c) => c.contains('시끄러운 곳') && c.contains('짱오락실')), isTrue);
      expect(cautions.any((c) => c.contains('유제품') && c.contains('베니케이크')), isTrue);
    });
  });

  group('G2. 만족도 표시', () {
    test('투표 화면과 같은 기준', () {
      expect(GroupRecommendService.fitLabel(0.9), '잘 맞아요');
      expect(GroupRecommendService.fitLabel(0.5), '괜찮아요');
      expect(GroupRecommendService.fitLabel(0.3), '조금 아쉬워요');
    });
  });

  group('G13. 메모의 "별로예요"는 못 먹는 것이 아니다', () {
    test('알레르기·못 먹음만 못 먹는 것으로', () {
      expect(GroupAiService.memoSaysCannotEat('회는 별로예요'), isFalse);
      expect(GroupAiService.memoSaysCannotEat('새우 알레르기 있어요'), isTrue);
      expect(GroupAiService.memoSaysCannotEat('못 먹는 음식: 오이'), isTrue);
    });
  });

  group('S13·G12. 말투', () {
    test("연인·소개팅이 아니면 제목에 '데이트'를 쓰지 않는다", () {
      // 2026-12-03 상황 목록을 바꿨다: 예전 '데이트'·'일상 데이트'는 '평소처럼 편하게'로 옮겨진다
      final friends = flow(who: ['친구'], situation: '평소처럼 편하게')
        ..meetingLocation = const SelectedLocation(displayName: '성수역 2호선', address: '서울 성동구 아차산로 100', x: 0, y: 0);
      const stops = [(category: '카페', info: '음식점 > 카페', timeRange: '')];
      expect(CourseTitle.build(friends, stops), isNot(contains('데이트')));
      final couple = flow(who: ['연인'], situation: '평소처럼 편하게')
        ..meetingLocation = const SelectedLocation(displayName: '성수역 2호선', address: '서울 성동구 아차산로 100', x: 0, y: 0);
      expect(CourseTitle.build(couple, stops), contains('데이트'));
    });

    test('AI 말투 규칙: 연인이 아니면 데이트 금지, 저녁 약속엔 저녁·밤', () {
      final rules = AiCourseService.wordingRules(flow(who: ['친구'], hour: 18));
      expect(rules, contains("'데이트'라는 말은 쓰지 마"));
      expect(rules, contains('저녁·밤'));
      expect(AiCourseService.wordingRules(flow(who: ['연인'], hour: 12)), isNot(contains('데이트')));
    });
  });
}
