import 'dart:convert';

import 'package:course_app/screens/shared_course_screen.dart';
import 'package:course_app/services/course_share_service.dart';
import 'package:course_app/services/weather_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kakao_flutter_sdk_share/kakao_flutter_sdk_share.dart';

/// 2026-12-07 카톡 코스 카드 (docs/specs/share.md)
const _stops = [
  SharedStop(
    name: '어니언 성수',
    category: '카페',
    time: '14:00~15:30',
    placeId: '1234567890',
    area: '성동구',
    lat: 37.544581,
    lng: 127.058433,
  ),
  SharedStop(name: '성수 방탈출', category: '활동', time: '15:40~17:00', placeId: '22', area: '성동구'),
  SharedStop(name: '소문난 감자탕', category: '식사', time: '17:10~18:30'),
];

final _course = SharedCourse(
  title: '성수 감성 코스',
  date: DateTime(2026, 12, 12),
  start: '14:00',
  end: '18:30',
  meeting: '성수역',
  stops: _stops,
);

String _raw(Object json) => base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');

/// Firestore 문서 자동 id처럼 생긴 20자
const _id = 'AbCdEfGhIjKlMnOpQrSt';

/// 짧은 링크 저장소 흉내 (저장한 코드를 기억한다)
class _FakeStore implements SharedCourseStore {
  final bool saves;
  final Object? loadError;
  final Map<String, String> codes = {};
  int loads = 0;

  _FakeStore({this.saves = true, this.loadError});

  @override
  Future<String?> save(String code) async {
    if (!saves) return null;
    codes[_id] = code;
    return _id;
  }

  @override
  Future<SharedCourse?> load(String id) async {
    loads++;
    if (loadError case final e?) throw e;
    return SharedCourse.decode(codes[id]);
  }
}

void main() {
  tearDown(() {
    CourseShareService.sendCardOverride = null;
    CourseShareService.sendTextOverride = null;
    CourseShareService.storeOverride = null;
    WeatherService.fake = null;
  });

  group('장소 정보 꺼내기', () {
    test('카카오맵 가게 링크 → 장소 id', () {
      expect(SharedStop.placeIdOf('http://place.map.kakao.com/12345'), '12345');
      expect(SharedStop.placeIdOf('https://place.map.kakao.com/m/678'), '678');
      expect(SharedStop.placeIdOf(''), '');
      expect(SharedStop.placeIdOf('https://map.naver.com/p/search/abc'), '');
    });

    test('동네: 주소의 시·구, 장소 정보 줄의 동', () {
      expect(SharedStop.areaFromAddress('서울 종로구 사직동 1-1'), '종로구');
      expect(SharedStop.areaFromAddress('경기 성남시 분당구 정자동'), '성남시');
      expect(SharedStop.areaFromAddress('종로구'), '');
      expect(SharedStop.areaFromInfo('한식 · 사직동 · 1km'), '사직동');
      expect(SharedStop.areaFromInfo('카페 · 성수동1가 · 300m'), '성수동1가');
      expect(SharedStop.areaFromInfo('카페 · 종로1가 · 300m'), '종로1가');
      expect(SharedStop.areaFromInfo('평점 4.5(120) · 보통 가격'), '');
      expect(SharedStop.areaFromInfo(''), '');
    });

    test('지도 링크: 가게 페이지 → 좌표 → 이름, 네이버는 이름 + 동네', () {
      expect(_stops[0].kakaoUri.toString(), 'https://place.map.kakao.com/1234567890');
      expect(const SharedStop(name: 'a b', lat: 37.5, lng: 127.0).kakaoUri.toString(),
          'https://map.kakao.com/link/map/a%20b,37.5,127.0');
      expect(_stops[2].kakaoUri.toString(), startsWith('https://map.kakao.com/link/search/'));
      expect(_stops[0].naverQuery, '어니언 성수 성동구');
      expect(const SharedStop(name: '성동구청', area: '성동구').naverQuery, '성동구청');
      expect(_stops[2].naverQuery, '소문난 감자탕');
    });
  });

  group('코스 코드', () {
    test('보내고 받으면 그대로 (좌표는 소수 넷째 자리까지, 가게 id가 있으면 좌표 대신 id)', () {
      final back = SharedCourse.decode(_course.encode())!;
      expect(back.title, '성수 감성 코스');
      expect(back.date, DateTime(2026, 12, 12));
      expect(back.whenLabel, '12/12(토) 14:00~18:30');
      expect(back.meeting, '성수역');
      expect([for (final s in back.stops) s.name], ['어니언 성수', '성수 방탈출', '소문난 감자탕']);
      expect(back.stops[0].placeId, '1234567890');
      expect(back.stops[0].area, '성동구');
      expect(back.stops[0].lat, isNull); // 가게 id로 연다
      expect(back.stops[1].lat, isNull);
      expect(back.stops[2].time, '17:10~18:30');
      expect(back.window, (DateTime(2026, 12, 12, 14), DateTime(2026, 12, 12, 18, 30)));
      expect(back.spot, (37.5446, 127.0584)); // 날씨용 자리는 코스에 하나
      // 가게 id가 없는 곳은 좌표로 카카오맵 핀을 찍는다
      final pin = SharedCourse.decode(
        const SharedCourse(title: 't', stops: [SharedStop(name: '공원', lat: 37.51, lng: 126.99)]).encode(),
      )!;
      expect(pin.stops.single.lat, 37.51);
      expect(pin.spot, (37.51, 126.99));
      // 주소에 그대로 넣을 수 있는 글자만
      expect(RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(_course.encode()), isTrue);
    });

    test('날짜·시간을 모르면 빈 채로, 밤을 넘기면 다음 날까지', () {
      const noWhen = SharedCourse(title: 't', stops: [SharedStop(name: 'a')]);
      final back = SharedCourse.decode(noWhen.encode())!;
      expect(back.date, isNull);
      expect(back.whenLabel, '');
      expect(back.window, isNull);
      expect(back.spot, isNull);
      final late = SharedCourse(title: 't', date: DateTime(2026, 12, 31), start: '22:00', end: '01:00', stops: _stops);
      expect(late.window, (DateTime(2026, 12, 31, 22), DateTime(2027, 1, 1, 1)));
      expect(SharedCourse(title: 't', date: DateTime(2026, 12, 12), start: '14:00', stops: _stops).whenLabel,
          '12/12(토) 14:00');
    });

    test('이상한 코드는 받지 않는다', () {
      expect(SharedCourse.decode(null), isNull);
      expect(SharedCourse.decode(''), isNull);
      expect(SharedCourse.decode('!!!'), isNull);
      expect(SharedCourse.decode(base64Url.encode(utf8.encode('not json'))), isNull);
      expect(SharedCourse.decode(_raw({'t': 'x', 'p': [['a']]})), isNull); // 버전 없음
      expect(SharedCourse.decode(_raw({'v': 2, 't': 'x', 'p': [['a']]})), isNull); // 모르는 버전
      expect(SharedCourse.decode(_raw({'v': 1, 't': 'x', 'p': []})), isNull); // 장소 없음
      expect(SharedCourse.decode(_raw({'v': 1, 't': 'x', 'p': 'a'})), isNull);
      expect(SharedCourse.decode(_raw([1, 2])), isNull);
    });

    test('받은 값 다듬기: 한국 밖 좌표·숫자가 아닌 장소 id·이상한 시각은 버리고 긴 글은 자른다', () {
      final back = SharedCourse.decode(_raw({
        'v': 1,
        't': '',
        'd': 'x',
        's': '25:99',
        'e': 3,
        'p': [
          ['가' * 100, '카페', '14:00~15:00', 'abc', '', 0.0, 0.0],
          [1, 2, 3],
          ['b', 5, null, '99', '종로구', 37.5, 127.0],
          ['c'],
          ['d'],
          ['e'],
        ],
      }))!;
      expect(back.title, '친구가 보낸 코스');
      expect(back.date, isNull);
      expect(back.start, '');
      expect(back.end, '');
      expect(back.stops.length, 3); // 이름 없는 값은 빼고 앞의 4개 중에서
      expect(back.stops[0].name.length, 60);
      expect(back.stops[0].placeId, '');
      expect(back.stops[0].lat, isNull);
      expect(back.stops[1].name, 'b');
      expect(back.stops[1].category, '');
      expect(back.stops[1].placeId, '99');
      expect(back.stops[1].lat, 37.5);
      expect(back.spot, (37.5, 127.0));
      // 날씨용 자리가 한국 밖이면 버린다
      expect(SharedCourse.decode(_raw({'v': 1, 't': 'x', 'g': [0, 0], 'p': [['a']]}))!.spot, isNull);
      expect(SharedCourse.decode(_raw({'v': 1, 't': 'x', 'g': [37.5, 127.0], 'p': [['a']]}))!.spot, (37.5, 127.0));
    });

    test('카톡 버튼 주소·웹 주소에서 꺼내기, 초대 링크는 아님', () {
      final code = _course.encode();
      expect(SharedCourse.fromLink('kakao7467af2b7c834391621fe76eb00db34d://kakaolink?c=$code')!.title, '성수 감성 코스');
      expect(SharedCourse.fromLink('https://course-80961.web.app/?c=$code')!.stops.length, 3);
      expect(SharedCourse.fromLink('https://course-80961.web.app/#/?c=$code'), isNull);
      expect(SharedCourse.fromLink('kakao7467af2b7c834391621fe76eb00db34d://kakaolink?invite=ABC123'), isNull);
      expect(SharedCourse.fromLink(null), isNull);
      expect(SharedCourse.fromLink(''), isNull);
    });

    test('짧은 링크(?s=문서 id)에서 id: 영문·숫자 12~40자만', () {
      expect(SharedCourse.shortIdOf('https://course-80961.web.app/?s=$_id'), _id);
      expect(SharedCourse.shortIdOf('kakao7467af2b7c834391621fe76eb00db34d://kakaolink?s=$_id'), _id);
      expect(SharedCourse.shortIdOf('https://course-80961.web.app/?s=short'), isNull);
      expect(SharedCourse.shortIdOf('https://course-80961.web.app/?s=../users/x'), isNull);
      expect(SharedCourse.shortIdOf('https://course-80961.web.app/?s=${'a' * 41}'), isNull);
      expect(SharedCourse.shortIdOf('https://course-80961.web.app/?c=${_course.encode()}'), isNull);
      expect(SharedCourse.shortIdOf(null), isNull);
    });

    test('긴 코스도 카드 크기(10KB) 안으로: 코드를 줄이고 카드 전체도 넉넉히 작다', () {
      final long = SharedCourse(
        title: '아주 긴 이름의 코스 ' * 6,
        date: DateTime(2026, 12, 12),
        start: '14:00',
        end: '22:00',
        meeting: '만나는 곳 이름이 아주 긴 어느 역 3번 출구 앞 광장 ' * 2,
        stops: [
          for (var i = 0; i < 3; i++)
            SharedStop(
              name: '이름이 정말 정말 긴 가게 이름 $i호점 본관 2층 ' * 3,
              category: '식사',
              time: '14:00~15:30',
              placeId: '1234567890',
              area: '성동구',
              lat: 37.544581,
              lng: 127.058433,
            ),
        ],
      );
      final code = long.encode();
      expect(code.length, lessThanOrEqualTo(SharedCourse.maxCodeLength));
      expect(SharedCourse.decode(code)!.stops.length, 3);
      // 카드 링크에는 코드 대신 문서 id만 담아서 카드가 작다 (카카오가 링크를 기기별로 펼쳐도 10KB 한참 아래)
      final template = CourseShareService.template(long, id: _id) as ListTemplate;
      final json = jsonEncode(template.toJson());
      expect(json, isNot(contains(code)));
      expect(utf8.encode(json).length, lessThan(3 * 1024));
      // 줄여도 날씨용 자리는 남는다, 보통 코스는 줄이지 않는다
      expect(SharedCourse.decode(code)!.spot, (37.5446, 127.0584));
      expect(_course.encode().length, lessThan(SharedCourse.maxCodeLength));
      expect(SharedCourse.decode(_course.encode())!.stops[0].name, '어니언 성수');
    });
  });

  group('카드', () {
    test('장소 2~3곳: 리스트 카드 (장소마다 한 줄, 버튼 "코스 보기"), 어디를 눌러도 웹 버전의 그 코스', () {
      final template = CourseShareService.template(_course, id: _id) as ListTemplate;
      expect(template.headerTitle, '성수 감성 코스 · 12/12(토) 14:00~18:30');
      expect(template.buttonTitle, '코스 보기');
      expect([for (final c in template.contents) c.title], ['1. 어니언 성수', '2. 성수 방탈출', '3. 소문난 감자탕']);
      expect(template.contents[0].description, '카페 · 14:00~15:30');
      expect(template.contents.every((c) => c.imageUrl == null), isTrue); // 사진은 넣지 않는다
      final link = template.headerLink;
      expect(link.mobileWebUrl.toString(), 'https://course-80961.web.app/?s=$_id');
      expect(link.webUrl, link.mobileWebUrl);
      // 앱 실행 값은 넣지 않는다: 넣으면 앱이 없는 안드로이드 친구에게 (이 앱이 없는) 플레이 스토어가 열린다
      expect(link.androidExecutionParams, isNull);
      expect(link.iosExecutionParams, isNull);
      for (final c in template.contents) {
        expect(c.link.mobileWebUrl, link.mobileWebUrl);
        expect(c.link.webUrl, link.mobileWebUrl);
        expect(c.link.androidExecutionParams, isNull);
      }
    });

    test('장소 1곳은 피드 카드, 4곳이면 앞의 3곳만 리스트에', () {
      final one = CourseShareService.template(SharedCourse(title: '한 곳', stops: [_stops[0]]), id: _id) as FeedTemplate;
      expect(one.content.title, '한 곳');
      expect(one.content.description, '어니언 성수 · 카페 · 14:00~15:30');
      expect(one.buttonTitle, '코스 보기');
      expect(one.content.link.mobileWebUrl.toString(), 'https://course-80961.web.app/?s=$_id');
      final four = CourseShareService.template(
        const SharedCourse(title: '네 곳', stops: [..._stops, SharedStop(name: '2차 술집', category: '술집')]),
        id: _id,
      ) as ListTemplate;
      expect(four.contents.length, 3);
      expect(SharedCourse.decode(const SharedCourse(title: '네 곳', stops: [..._stops, SharedStop(name: '넷째')]).encode())!
          .stops
          .length, 4);
    });

    test('카카오톡이 없을 때 보내는 글: 장소 링크와 코스 보기 링크 (저장했으면 짧은 링크, 못 했으면 코드를 담은 긴 링크)', () {
      final text = CourseShareService.text(_course, id: _id);
      expect(text, startsWith('[Co:urse] 성수 감성 코스\n12/12(토) 14:00~18:30\n만나는 곳: 성수역\n'));
      expect(text, contains('1. 어니언 성수 (카페) 14:00~15:30\n   https://place.map.kakao.com/1234567890'));
      expect(text, contains('3. 소문난 감자탕 (식사) 17:10~18:30\n   https://map.kakao.com/link/search/'));
      expect(text, endsWith('코스 보기: https://course-80961.web.app/?s=$_id'));
      expect(text, isNot(contains('googleapis')));
      expect(CourseShareService.text(_course), endsWith('코스 보기: https://course-80961.web.app/?c=${_course.encode()}'));
    });

    test('보내기: 저장하고 카드로, 카드가 안 되면 짧은 링크 글로, 저장을 못 하면 긴 링크 글로', () async {
      final texts = <String>[];
      final cards = <DefaultTemplate>[];
      final store = _FakeStore();
      CourseShareService.storeOverride = store;
      CourseShareService.sendTextOverride = (text, subject) async => texts.add(text);
      CourseShareService.sendCardOverride = (template) async {
        cards.add(template);
        return true;
      };
      expect(await CourseShareService.share(_course), isTrue);
      expect(texts, isEmpty);
      expect((cards.single as ListTemplate).headerLink.mobileWebUrl.toString(), endsWith('?s=$_id'));
      // 저장한 코드로 받는 쪽이 같은 코스를 연다
      expect((await store.load(_id))!.stops.map((s) => s.name), ['어니언 성수', '성수 방탈출', '소문난 감자탕']);

      CourseShareService.sendCardOverride = (template) async => false;
      expect(await CourseShareService.share(_course), isFalse);
      expect(texts.single, endsWith('?s=$_id'));

      // 로그인 전·연결 문제로 저장을 못 하면 카드는 시도하지 않고 긴 링크 글로
      texts.clear();
      cards.clear();
      CourseShareService.storeOverride = _FakeStore(saves: false);
      CourseShareService.sendCardOverride = (template) async {
        cards.add(template);
        return true;
      };
      expect(await CourseShareService.share(_course), isFalse);
      expect(cards, isEmpty);
      expect(texts.single, endsWith('?c=${_course.encode()}'));
    });
  });

  group('받은 코스 화면', () {
    testWidgets('제목·약속 시간·만나는 곳·장소 순서, 지도 버튼, 날씨', (tester) async {
      final windows = <(DateTime, DateTime)>[];
      WeatherService.fake = (lat, lng, from, to) {
        windows.add((from, to));
        return null;
      };
      await tester.pumpWidget(MaterialApp(home: SharedCourseScreen(course: SharedCourse.decode(_course.encode())!)));
      await tester.pump();
      expect(find.text('받은 코스'), findsOneWidget);
      expect(find.text('성수 감성 코스'), findsOneWidget);
      expect(find.text('12/12(토) 14:00~18:30'), findsOneWidget);
      expect(find.text('만나는 곳 · 성수역'), findsOneWidget);
      expect(find.text('어니언 성수'), findsOneWidget);
      expect(find.text('카페 · 14:00~15:30'), findsOneWidget);
      expect(find.text('카카오맵'), findsNWidgets(3));
      expect(find.text('네이버 지도'), findsNWidgets(3));
      expect(windows.single, (DateTime(2026, 12, 12, 14), DateTime(2026, 12, 12, 18, 30)));
      expect(find.text('나도 코스 짜 보기'), findsOneWidget);
    });

    testWidgets('짧은 링크: 불러오는 동안 기다리게 하고, 불러오면 코스', (tester) async {
      WeatherService.fake = (lat, lng, from, to) => null;
      final store = _FakeStore();
      await store.save(_course.encode());
      await tester.pumpWidget(MaterialApp(home: SharedCourseLoaderScreen(id: _id, store: store)));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('받은 코스'), findsOneWidget);
      await tester.pump();
      await tester.pump();
      expect(find.text('성수 감성 코스'), findsOneWidget);
      expect(find.text('어니언 성수'), findsOneWidget);
      expect(store.loads, 1);
    });

    testWidgets('짧은 링크: 없는 코스면 알리고, 연결 문제면 다시 시도', (tester) async {
      await tester.pumpWidget(MaterialApp(home: SharedCourseLoaderScreen(id: _id, store: _FakeStore())));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('코스를 찾지 못했어요'), findsOneWidget);
      expect(find.text('다시 시도'), findsNothing);
      expect(find.text('Co:urse 홈으로'), findsOneWidget);

      final broken = _FakeStore(loadError: Exception('연결 끊김'));
      await tester.pumpWidget(MaterialApp(home: SharedCourseLoaderScreen(id: '${_id}x', store: broken)));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('코스를 불러오지 못했어요'), findsOneWidget);
      await tester.tap(find.text('다시 시도'));
      await tester.pump();
      await tester.pump();
      expect(broken.loads, 2);
    });
  });
}
