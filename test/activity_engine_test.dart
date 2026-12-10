import 'package:course_app/models/models.dart';
import 'package:course_app/models/weather.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-03 활동 세분화 A안 (reports/활동 카테고리 세분화 안 2026-12-02.md):
/// 추천 엔진이 활동 표(대분류 = 알아서, 하위 = 그것만)로 검색어·판단·안내를 정하는지
void main() {
  KakaoPlace place(String name, String category) => KakaoPlace(
        id: name,
        name: name,
        categoryName: category,
        addressName: '',
        roadAddressName: '',
        phone: '',
        placeUrl: '',
        x: 126.92,
        y: 37.55,
        distance: 0,
      );

  CourseFlowData flow({
    List<String> activities = const [],
    List<String> who = const [],
    int hour = 14,
    int hours = 4,
  }) =>
      CourseFlowData(mode: FlowMode.solo)
        ..activities.addAll(activities)
        ..withWhom.addAll(who)
        ..startTime = TimeOfDay(hour: hour, minute: 0)
        ..durationHours = hours
        ..courseSlots.addAll(['식사', '활동']);

  final bowling = place('스트라이크 볼링장', '스포츠,레저 > 볼링장');
  final rink = place('목동아이스링크', '스포츠,레저 > 스케이트장 > 아이스링크');

  group('검색어', () {
    test('하위를 고르면 그 하위 검색어가 맨 앞, 같은 대분류의 다른 하위 검색어도 2개 (근처에 없을 때 대신)', () {
      final queries = CourseApiService().defaultQueries('활동', flow(activities: ['스케이트'], who: ['친구']));
      expect(queries.take(2), ['아이스링크', '롤러장']);
      expect(queries, containsAll(['볼링장', '당구장']));
      expect(queries.length, lessThanOrEqualTo(6));
    });

    test('대분류만 고르면(알아서) 예전 칩과 같은 검색어 (놀이 = 예전 게임·오락)', () {
      final queries = CourseApiService().defaultQueries('활동', flow(activities: ['놀이']));
      expect(queries.take(3), ['보드게임카페', '방탈출', '오락실']);
    });

    // 직접 고른 하위는 설문 칩이 흐린 것과 같은 기준: 시간대 표가 '닫음'일 때만 빼고, '일부만 엶'이면 찾은 뒤 영업시간으로 거른다
    test('밤에도 일부 여는 하위(클라이밍)는 고르면 찾고, 같은 운동의 다른 곳도 같이 찾는다', () {
      final queries = CourseApiService().defaultQueries('활동', flow(activities: ['클라이밍'], hour: 20, hours: 3));
      expect(queries.first, '클라이밍');
      expect(queries, contains('볼링장'));
    });

    test('그 시간대에 닫는 하위(밤 고양이카페)는 찾지 않고 같은 동물의 다른 곳을 찾는다', () {
      final queries = CourseApiService().defaultQueries('활동', flow(activities: ['고양이카페'], hour: 20, hours: 3));
      expect(queries, isNot(contains('고양이카페')));
      expect(queries, contains('애견카페'));
    });

    test('저녁에 대분류 알아서(만들기)는 공방 검색어를 빼고, 하위(반지)를 직접 고르면 찾는다', () {
      const workshops = ['원데이클래스', '반지공방', '향수공방', '도자기공방'];
      final any = CourseApiService().defaultQueries('활동', flow(activities: ['만들기'], hour: 17, hours: 3));
      expect(any.where(workshops.contains), isEmpty);
      final ring = CourseApiService().defaultQueries('활동', flow(activities: ['반지'], hour: 17, hours: 3));
      expect(ring.first, '반지공방');
    });

    // 2026-12-07 사용자 요청 (고른 취향을 대분류로 바꾸지 않기): 전에는 인형뽑기·가챠만 고르면 놀이 검색어(보드게임카페)로 찾았다
    test('잠깐 하위(인형뽑기·가챠·셀프사진관)만 고르면 한 칸을 그것으로 찾고, 근처에 없을 때를 위해 같은 대분류도 찾는다', () {
      final gacha = CourseApiService().defaultQueries('활동', flow(activities: ['인형뽑기·가챠']));
      expect(gacha.take(2), ['가챠샵', '인형뽑기']);
      expect(gacha, contains('보드게임카페'), reason: '근처에 없으면 같은 놀이에서 대신 (코스 안내가 알린다)');
      // 혼자면 같은 놀이 중 혼자 해도 되는 오락실로 대신 찾는다
      final alone = CourseApiService().defaultQueries('활동', flow(activities: ['인형뽑기·가챠'], who: ['혼자']));
      expect(alone.take(3), ['가챠샵', '인형뽑기', '오락실']);
      expect(alone, isNot(contains('보드게임카페')));
      expect(CourseApiService().defaultQueries('활동', flow(activities: ['셀프사진관'])).first, '셀프사진관');
    });

    test('셀프사진관(즉석사진)은 한 칸으로 고른 사람에게만 활동 후보로 남긴다', () {
      expect(CourseApiService.keepsPhotoBooth(flow(activities: ['셀프사진관'])), isTrue);
      expect(CourseApiService.keepsPhotoBooth(flow(activities: ['셀프사진관', '인형뽑기·가챠'])), isTrue);
      expect(CourseApiService.keepsPhotoBooth(flow(activities: ['셀프사진관', '전시'])), isFalse, reason: '전시가 한 칸, 셀프사진관은 가는 길에');
      expect(CourseApiService.keepsPhotoBooth(flow(activities: ['이색 체험'])), isFalse);
      expect(CourseApiService.keepsPhotoBooth(flow()), isFalse);
    });

    test('직접 찾기 칩: 고른 하위·대분류가 맨 앞, 칩 이름은 고른 말 그대로', () {
      final kinds = CourseApiService.editSearchKinds('활동', flow(activities: ['클라이밍', '놀이']));
      expect(kinds.take(2).map((k) => k.$1), ['클라이밍', '놀이']);
      expect(kinds.first.$2, ['클라이밍']);
      expect(kinds[1].$2, containsAll(['보드게임카페', '방탈출']));
      // 기본 칩은 뒤에 그대로
      expect(kinds.map((k) => k.$1), containsAll(['명소·거리', '놀거리', '공원']));
    });
  });

  group('누구와 맞지 않는 곳', () {
    final sauna = place('행복사우나', '가정,생활 > 목욕,사우나 > 사우나');
    final ps = place('플스존 PS5 홍대점', '가정,생활 > 여가시설 > PC방');
    final karaoke = place('코인노래연습장', '가정,생활 > 여가시설 > 노래방');

    test('활동 표의 맞지 않음: 연인과 사우나, 부모님과 플스방, 반려동물과 고양이카페는 뺀다', () {
      expect(CourseApiService.activityUnfitFor(sauna, flow(who: ['연인'])), isTrue);
      expect(CourseApiService.activityUnfitFor(ps, flow(activities: ['놀이'], who: ['부모님'])), isTrue);
      final cats = place('집사의하루 홍대점', '음식점 > 카페 > 테마카페 > 고양이카페');
      expect(CourseApiService.activityUnfitFor(cats, flow(activities: ['동물'], who: ['반려동물과'])), isTrue);
      expect(CourseApiService.activityUnfitFor(cats, flow(activities: ['동물'], who: ['친구'])), isFalse);
      // 반려동물과 동물(알아서)이면 고양이카페·아쿠아리움은 찾지 않는다
      final queries = CourseApiService().defaultQueries('활동', flow(activities: ['동물'], who: ['반려동물과']));
      expect(queries.first, '반려견놀이터');
      expect(queries, isNot(contains('고양이카페')));
      expect(queries, isNot(contains('아쿠아리움')));
    });

    // 2026-12-07 사용자 의견: 혼자 저녁 코스에 보드게임카페 '레드버튼' ("혼자서도 즐거운 보드게임 공간")
    test('혼자면 방탈출·보드게임카페는 뺀다 (놀이 알아서여도). 하위를 직접 고르면 괜찮다', () {
      final board = place('레드버튼 광명하안점', '가정,생활 > 여가시설 > 보드카페');
      final escape = place('비트포비아 홍대던전', '가정,생활 > 여가시설 > 방탈출카페');
      expect(CourseApiService.activityUnfitFor(board, flow(who: ['혼자'])), isTrue);
      expect(CourseApiService.activityUnfitFor(escape, flow(who: ['혼자'])), isTrue);
      expect(CourseApiService.activityUnfitFor(board, flow(activities: ['놀이'], who: ['혼자'])), isTrue);
      expect(CourseApiService.activityUnfitFor(board, flow(activities: ['보드게임'], who: ['혼자'])), isFalse);
      expect(CourseApiService.activityUnfitFor(board, flow(who: ['친구'])), isFalse);
      // 혼자 해도 되는 놀이는 그대로
      expect(CourseApiService.activityUnfitFor(karaoke, flow(who: ['혼자'])), isFalse);
    });

    test('혼자 저녁 활동 검색어에 보드게임카페·방탈출이 없다 (상황·기본 검색어에서도). 놀이 알아서는 오락실로', () {
      for (final situation in [null, '평소처럼 편하게', '신나게 놀기', '오랜만의 만남']) {
        final data = flow(who: ['혼자'], hour: 19, hours: 3)..situation = situation;
        final queries = CourseApiService().defaultQueries('활동', data);
        expect(queries, isNot(contains('보드게임카페')), reason: '$situation');
        expect(queries, isNot(contains('방탈출')), reason: '$situation');
        expect(queries, isNotEmpty, reason: '$situation');
      }
      final play = CourseApiService().defaultQueries('활동', flow(activities: ['놀이'], who: ['혼자']));
      expect(play.first, '오락실');
      expect(play, isNot(contains('보드게임카페')));
      // 보드게임을 직접 고르면 찾는다
      expect(CourseApiService().defaultQueries('활동', flow(activities: ['보드게임'], who: ['혼자'])).first, '보드게임카페');
    });

    test('하위를 직접 골랐으면 괜찮고, 대분류 알아서에 맞는 곳도 예전처럼 괜찮다', () {
      expect(CourseApiService.activityUnfitFor(sauna, flow(activities: ['사우나'], who: ['연인'])), isFalse);
      // 부모님과 놀이(예전 게임·오락)를 골랐으면 노래방도 괜찮다
      expect(CourseApiService.activityUnfitFor(karaoke, flow(activities: ['놀이'], who: ['부모님'])), isFalse);
      expect(CourseApiService.activityUnfitFor(karaoke, flow(who: ['부모님'])), isTrue);
    });

    test('잡음 업종이어도 활동 표의 하위면 남긴다 (PC방 업종의 플스방, 미용 업종의 퍼스널컬러)', () {
      expect(CourseApiService.isActivityNoise(ps), isFalse);
      expect(CourseApiService.isActivityNoise(place('스타 PC방', '가정,생활 > 여가시설 > PC방')), isTrue);
      expect(CourseApiService.isActivityNoise(place('컬러풀 퍼스널컬러', '서비스,산업 > 미용 > 메이크업')), isFalse);
      expect(CourseApiService.isActivityNoise(place('예쁜머리', '서비스,산업 > 미용 > 미용실')), isTrue);
    });
  });

  group('오래 걸리는 활동', () {
    test('영화 말고 찜질방·한복 입기도 2시간짜리, 쉼 알아서는 아니다', () {
      expect(CourseApiService.wantsLongActivity(flow(activities: ['영화'])), isTrue);
      expect(CourseApiService.wantsLongActivity(flow(activities: ['찜질방'])), isTrue);
      expect(CourseApiService.wantsLongActivity(flow(activities: ['한복 입기'])), isTrue);
      expect(CourseApiService.wantsLongActivity(flow(activities: ['쉼'])), isFalse);
      expect(CourseApiService.isLongActivity(place('드래곤힐스파', '가정,생활 > 목욕,사우나 > 찜질방')), isTrue);
      expect(CourseApiService.isLongActivity(bowling), isFalse);
    });

    test('짧은 칸이면 찜질방을 못 넣었다고 알린다', () {
      final notices = CourseApiService.courseNotices(
        flow(activities: ['찜질방']),
        chosen: [('활동', bowling)],
        activityAt: DateTime(2026, 12, 5, 15),
        activityStay: 60,
      );
      expect(notices, contains('찜질방은 2시간쯤 걸려서 이번 코스 시간에는 넣지 못했어요. 함께 보낼 시간을 늘리면 넣을 수 있어요'));
    });
  });

  group('대신 고른 것 안내', () {
    test('고른 하위가 근처에 없어 같은 대분류의 다른 곳을 넣었으면 알린다', () {
      final notices = CourseApiService.courseNotices(
        flow(activities: ['스케이트']),
        chosen: [('활동', bowling)],
        activityAt: DateTime(2026, 12, 5, 15),
        activityStay: 90,
      );
      expect(notices, contains('근처에 스케이트장이 없어서 같은 운동 중에서 볼링장으로 골랐어요'));
    });

    test('고른 하위가 들어갔으면 알리지 않는다', () {
      final notices = CourseApiService.courseNotices(
        flow(activities: ['스케이트']),
        chosen: [('활동', rink)],
        activityAt: DateTime(2026, 12, 5, 15),
        activityStay: 90,
      );
      expect(notices, isEmpty);
    });

    test('그 시각에 닫는 활동은 닫았다고만 알린다 (대신 고름 안내와 겹치지 않게)', () {
      final notices = CourseApiService.courseNotices(
        flow(activities: ['전시', '고양이카페']),
        chosen: [('활동', bowling)],
        activityAt: DateTime(2026, 12, 5, 21, 30),
        activityStay: 60,
      );
      expect(notices, ['밤에는 전시·고양이카페 장소가 대부분 닫아서 그 시간에 갈 수 있는 곳으로 골랐어요']);
    });

    test('밤에도 일부 여는 하위(클라이밍)를 못 넣었으면 닫았다고 하지 않고 대신 고른 것을 알린다', () {
      final notices = CourseApiService.courseNotices(
        flow(activities: ['클라이밍']),
        chosen: [('활동', bowling)],
        activityAt: DateTime(2026, 12, 5, 21, 30),
        activityStay: 60,
      );
      expect(notices, ['근처에 클라이밍장이 없어서 같은 운동 중에서 볼링장으로 골랐어요']);
    });

    // 2026-12-07 사용자 요청 (고른 취향을 알아서 바꾸지 않기, 바꾸면 알리기):
    // 인형뽑기·가챠만 골랐는데 보드게임카페 '레드버튼'이 아무 말 없이 들어갔다
    final at = DateTime(2026, 12, 5, 15);
    final board = place('레드버튼 광명하안점', '가정,생활 > 여가시설 > 보드카페');
    final claw = place('뽑기천국 합정점', '가정,생활 > 여가시설 > 뽑기방');

    test('잠깐 하위만 골랐는데 근처에 없어 같은 대분류에서 골랐으면 알리고, 들어갔으면 알리지 않는다', () {
      List<String> notices(KakaoPlace activity) => CourseApiService.courseNotices(
            flow(activities: ['인형뽑기·가챠']),
            chosen: [('활동', activity)],
            activityAt: at,
            activityStay: 60,
          );
      expect(notices(board), ['근처에 인형뽑기·가챠가 없어서 같은 놀이 중에서 보드게임 카페로 골랐어요']);
      expect(notices(claw), isEmpty);
    });

    test('고른 활동을 근처에서 찾지 못해 다른 대분류의 곳을 넣었으면 알린다 (대분류 알아서도)', () {
      List<String> notices(List<String> activities) => CourseApiService.courseNotices(
            flow(activities: activities),
            chosen: [('활동', bowling)],
            activityAt: at,
            activityStay: 60,
          );
      expect(notices(['동물']), ['근처에서 고른 활동(동물)을 찾지 못해서 다른 활동으로 골랐어요']);
      expect(notices(['전시', '스케이트']), ['근처에 스케이트장이 없어서 같은 운동 중에서 볼링장으로 골랐어요', '근처에서 고른 활동(전시)을 찾지 못해서 다른 활동으로 골랐어요']);
      // 다른 활동과 같이 고른 잠깐 하위는 한 칸에 넣지 않는다 (가는 길 안내가 따로 알린다)
      expect(notices(['인형뽑기·가챠', '전시']), ['근처에서 고른 활동(전시)을 찾지 못해서 다른 활동으로 골랐어요']);
      // 고른 것 중 하나라도 들어갔으면 알리지 않는다
      expect(notices(['전시', '볼링']), isEmpty);
    });

    test('비·눈으로 실내에서 찾느라 빠진 야외 활동은 날씨 줄만 알린다 (활동 줄을 또 넣지 않는다)', () {
      final data = flow(activities: ['산책·명소'])
        ..weather = CourseWeather(
          from: at,
          to: at.add(const Duration(hours: 4)),
          hours: [HourWeather(time: at, temp: 5, rainChance: 80, code: 63, precip: 2)],
        );
      final notices = CourseApiService.courseNotices(data, chosen: [('활동', bowling)], activityAt: at, activityStay: 60);
      expect(notices.where((n) => n.contains('고른 활동')), isEmpty);
      expect(notices.where((n) => n.contains('실내')), isNotEmpty, reason: '$notices');
    });

    test('고른 음식(칩)이 식사 칸에 들어가지 않았으면 알린다. 직접 적은 음식은 업종에 안 드러나서 알리지 않는다', () {
      final sushi = place('스시정 합정점', '음식점 > 일식 > 초밥,롤');
      final bibimbap = place('전주비빔밥 합정점', '음식점 > 한식');
      List<String> notices(List<String> foods, KakaoPlace meal) =>
          CourseApiService.courseNotices(flow()..foodTypes.addAll(foods), chosen: [('식사', meal)]);
      expect(notices(['한식'], sushi), ['근처에서 고른 음식(한식)을 찾지 못해서 다른 음식으로 골랐어요']);
      expect(notices(['한식', '중식'], sushi), ['근처에서 고른 음식(한식, 중식)을 찾지 못해서 다른 음식으로 골랐어요']);
      // 2026-12-08 음식 1·2·3순위: 1순위가 아닌 음식 가게가 들어갔으면 1순위가 마땅치 않았다고 알린다
      expect(notices(['한식', '일식'], sushi), ['1순위 한식 가게가 근처에 마땅치 않아 2순위인 일식 가게로 골랐어요']);
      expect(notices(['국물요리', '초밥·회'], sushi), ['1순위 한식 국물요리 가게가 근처에 마땅치 않아 2순위인 일식 초밥·회 가게로 골랐어요']);
      expect(notices(['일식', '한식'], sushi), isEmpty);
      expect(notices(['한식'], bibimbap), isEmpty);
      // 세부를 골랐으면 같은 한식이라도 그 종류가 아니면 찾지 못한 것이다 (고른 취향 먼저)
      // 2026-12-08 (혼자 코스 시험 S07): 그래도 같은 갈래면 '다른 음식'이 아니라 같은 갈래의 다른 가게라고 알린다
      expect(notices(['국물요리'], bibimbap), ['근처에서 국물요리 가게를 찾지 못해서 다른 한식 가게로 골랐어요']);
      expect(notices(['국물요리', '면요리'], bibimbap), ['근처에서 국물요리·면요리 가게를 찾지 못해서 다른 한식 가게로 골랐어요']);
      expect(notices(['국물요리'], sushi), ['근처에서 고른 음식(한식(국물요리))을 찾지 못해서 다른 음식으로 골랐어요']);
      expect(notices(['칼국수'], sushi), isEmpty);
    });
  });

  group('모임 만족도 (보고서 5.8: 같은 하위 1, 같은 대분류 0.5)', () {
    test('고른 것에 맞으면 1, 같은 대분류의 다른 하위면 가운데, 다른 대분류면 낮게', () {
      double fit(List<String> chosen) => GroupRecommendService.activityFit(chosen, bowling.categoryName, bowling.name);
      expect(fit(['볼링']), 1.0);
      expect(fit(['운동']), 1.0);
      expect(fit(['클라이밍']), 0.65);
      expect(fit(['전시']), 0.3);
    });
  });
}
