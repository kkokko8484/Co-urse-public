import 'package:course_app/models/models.dart';
import 'package:course_app/services/course_title.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CourseFlowData _data({
  String? place,
  List<String> who = const [],
  String? situation,
  String note = '',
  int hour = 18,
  DateTime? date,
}) {
  final d = CourseFlowData(mode: FlowMode.solo)
    ..startTime = TimeOfDay(hour: hour, minute: 0)
    ..date = date ?? DateTime(2026, 11, 18) // 수요일
    ..situation = situation
    ..situationNote = note;
  if (place != null) {
    d.meetingLocation = SelectedLocation(displayName: place, address: '', x: 127, y: 37.5);
  }
  d.withWhom.addAll(who);
  return d;
}

/// 코스 장소 하나 (카카오 업종 · 주소 · 거리 형식의 정보)
TitleStop _s(String category, String kind, {String time = ''}) =>
    (category: category, info: '$kind · 서울 종로구 필운대로 1 · 120m', timeRange: time);

final _cafe = _s('카페', '음식점 > 카페', time: '18:00 ~ 19:45');
final _tower = _s('활동', '여행 > 관광,명소 > 전망대', time: '19:45 ~ 22:00');
final _hanjeongsik = _s('식사', '음식점 > 한식 > 한정식', time: '18:00 ~ 19:30');
final _dessert = _s('카페', '음식점 > 카페 > 디저트카페', time: '19:30 ~ 20:30');
final _park = _s('활동', '여행 > 공원 > 도시근린공원', time: '20:30 ~ 22:00');

void main() {
  group('코스 느낌으로 짓는다 (2026-11-25: 만날 곳 이름은 넣지 않는다)', () {
    test('고른 예시', () {
      final data = _data(place: '배화여자대학교', who: ['혼자']);
      expect(CourseTitle.build(data, [_cafe, _tower]), '카페와 야경으로 채운 저녁');
      expect(CourseTitle.build(data, [_hanjeongsik, _dessert, _park]), '한정식, 디저트, 산책으로 채운 저녁');
      expect(CourseTitle.build(data, [_hanjeongsik, _park]), '한정식과 산책으로 채운 저녁');
      expect(CourseTitle.build(data, [_cafe, _tower]), isNot(contains('배화여대')));
    });

    test('상황이 있으면 끝말이 상황, 주말이면 "주말 오후"', () {
      final pasta = _s('식사', '음식점 > 양식 > 이탈리안');
      final wine = _s('술집', '음식점 > 술집 > 와인바');
      // 2026-12-03 상황 목록을 바꿨다: 예전 '기념일'은 축하할 날 + 적은 말 '기념일'로 옮겨진다
      expect(CourseTitle.build(_data(who: ['연인'], situation: '축하할 날', note: '기념일'), [pasta, wine]), '파스타와 와인으로 채운 기념일');
      expect(CourseTitle.build(_data(who: ['친구'], situation: '축하할 날'), [pasta, wine]), '파스타와 와인으로 채운 특별한 날');
      expect(CourseTitle.build(_data(hour: 14, date: DateTime(2026, 11, 21)), [_s('카페', '음식점 > 카페')]), '카페로 채운 주말 오후');
    });

    test('전망대는 저녁부터 야경, 낮에는 전망대', () {
      final dayTower = _s('활동', '여행 > 관광,명소 > 전망대', time: '14:00 ~ 16:00');
      expect(CourseTitle.build(_data(hour: 13), [_s('식사', '음식점 > 한식'), dayTower]), '한식과 전망대로 채운 점심');
    });

    test('체인점은 가게 이름 대신 업종, 모르는 업종은 칸 이름', () {
      final starbucks = _s('카페', '음식점 > 카페 > 커피전문점 > 스타벅스');
      expect(CourseTitle.feelWord(starbucks, hour: 18), '커피');
      // 모임 후보처럼 업종 맨 끝 칸(가게 이름)만 있으면 칸 이름으로
      expect(CourseTitle.feelWord((category: '카페', info: '스타벅스 · 서울 종로구', timeRange: ''), hour: 18), '카페');
      expect(CourseTitle.feelWord((category: '활동', info: '', timeRange: ''), hour: 18), '나들이');
      expect(CourseTitle.feelWord(_s('활동', '여행 > 테마파크 > 놀이공원'), hour: 18), '놀이공원');
      expect(CourseTitle.feelWord(_s('활동', '음식점 > 카페 > 테마카페 > 보드카페'), hour: 18), '보드게임');
    });

    test('받침에 맞는 조사', () {
      final escape = _s('활동', '여가시설 > 방탈출카페');
      expect(CourseTitle.build(_data(), [_s('카페', '음식점 > 카페'), escape]), '카페와 방탈출로 채운 저녁');
      expect(CourseTitle.build(_data(), [_hanjeongsik, _s('카페', '음식점 > 카페')]), '한정식과 카페로 채운 저녁');
    });

    test('길면 가운뎃점으로 줄여 20자 안', () {
      final title = CourseTitle.build(_data(date: DateTime(2026, 11, 21)), [
        _s('식사', '음식점 > 양식 > 스테이크,립'),
        _s('카페', '음식점 > 카페 > 북카페'),
        _s('활동', '문화,예술 > 공방 > 원데이클래스'),
      ]);
      expect(title.length, lessThanOrEqualTo(CourseTitle.maxLength));
      expect(title, '스테이크·북카페·원데이클래스 저녁');
    });

    test("연인·소개팅이 아니면 '데이트' 대신 시간대", () {
      expect(CourseTitle.build(_data(who: ['친구'], situation: '평소처럼 편하게'), [_cafe]), '카페로 채운 저녁');
      expect(CourseTitle.build(_data(who: ['연인'], situation: '평소처럼 편하게'), [_cafe]), '카페로 채운 데이트');
    });

    test('장소가 없으면 "저녁 코스"', () {
      expect(CourseTitle.build(_data(), const []), '저녁 코스');
    });
  });

  group('장소를 고친 뒤 이름 (2026-11-25: 한옥달을 뺐는데 "한옥달에서 즐기는 저녁"이 남았다)', () {
    const ai = '한옥달에서 즐기는 저녁';
    const before = ['한옥달', '통인스윗', '사직근린공원'];
    final data = _data();
    final dessert = _s('카페', '음식점 > 카페 > 디저트카페', time: '18:00 ~ 19:45');
    final park = _s('활동', '여행 > 공원 > 도시근린공원', time: '19:45 ~ 22:00');

    test('장소를 빼거나 바꾸면 고친 코스로 바로 다시 짓는다', () {
      expect(
        CourseTitle.afterEdit(title: ai, before: before, after: const ['통인스윗', '사직근린공원'], data: data, stops: [dessert, park]),
        '디저트와 산책으로 채운 저녁',
      );
    });

    test('순서를 바꿔도 다시 짓는다', () {
      expect(
        CourseTitle.afterEdit(
          title: ai,
          before: before,
          after: const ['통인스윗', '한옥달', '사직근린공원'],
          data: data,
          stops: [dessert, _hanjeongsik, park],
        ),
        '디저트, 한정식, 산책으로 채운 저녁',
      );
    });

    test('처음 코스 그대로면 처음 이름', () {
      expect(
        CourseTitle.afterEdit(title: ai, before: before, after: before, data: data, stops: [_hanjeongsik, dessert, park]),
        ai,
      );
    });
  });
}
