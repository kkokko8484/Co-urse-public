import 'dart:convert';

import 'package:course_app/models/models.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/screens/api_course_recommend_screen.dart';
import 'package:course_app/screens/place_detail_screen.dart';
import 'package:course_app/screens/screen_restorer.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/restore_codec.dart';
import 'package:course_app/services/screen_restore.dart';
import 'package:course_app/widgets/schedule_save.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 웹에서 보던 화면 되살리기 (2026-12-09, services/screen_restore.dart):
/// 아이폰 사파리에서 네이버 지도에 다녀오면 페이지가 다시 열려 홈으로 돌아가던 문제.

class _MemoryStorage extends RestoreStorage {
  final Map<String, String> session = {};
  final Map<String, String> local = {};

  @override
  String? read(String key, {required bool session}) => (session ? this.session : local)[key];

  @override
  void write(String key, String? value, {required bool session}) {
    final map = session ? this.session : local;
    if (value == null) {
      map.remove(key);
    } else {
      map[key] = value;
    }
  }
}

CourseStop _stop(String name, String category, {double x = 126.92, double y = 37.55}) {
  final kind = {
    '식사': (Icons.restaurant, const Color(0xFFE8734A)),
    '카페': (Icons.local_cafe, const Color(0xFFC98B4A)),
    '활동': (Icons.park, const Color(0xFF4A7BC9)),
  }[category]!;
  return CourseStop(
    category: category,
    timeRange: '18:00 ~ 19:30',
    name: name,
    info: '음식점 > 한식 · 서울 마포구 서교동 · 120m',
    icon: kind.$1,
    color: kind.$2,
    x: x,
    y: y,
    placeUrl: 'http://place.map.kakao.com/12345',
    reason: '조용히 이야기 나누기 좋아요',
    photoUrl: 'https://places.googleapis.com/v1/places/abc/photos/def/media?maxWidthPx=400',
    rating: 4.4,
    ratingCount: 321,
    googlePlaceId: 'ChIJabc',
    verified: '평점 4.4(321) · 최근 3개월 블로그 12개',
  );
}

RecommendedCourse _course() => RecommendedCourse(
      headerTitle: '홍대 골목 저녁 코스',
      stops: [_stop('소금집', '식사'), _stop('앤트러사이트', '카페', x: 126.921), _stop('경의선숲길', '활동', x: 126.925)],
      estimatedDuration: '4시간',
      detail: const PlaceDetail(
        category: '한식',
        rating: 0,
        reviewCount: 0,
        description: '선택한 위치 주변의 실제 장소입니다.',
        hours: '영업시간은 장소 상세 페이지에서 확인해주세요.',
        menu: '-',
        priceRange: '-',
        facility: '02-000-0000',
        icon: Icons.restaurant,
        color: Color(0xFFE8734A),
      ),
      detailStopIndex: 0,
      summary: '골목 맛집에서 시작해요',
      aiGenerated: true,
      notice: '이 동네는 가게가 적어서 조금 멀리까지 찾았어요',
      skippedPlaces: const ['예전가게'],
    );

CourseFlowData _flow() => CourseFlowData(mode: FlowMode.solo)
  ..date = DateTime(2026, 12, 12)
  ..startTime = const TimeOfDay(hour: 17, minute: 30)
  ..durationHours = 5
  ..meetingLocation = const SelectedLocation(displayName: '홍대입구역', address: '서울 마포구 양화로 160', x: 126.924, y: 37.557)
  ..startPlace = StartPlace(
    id: '99',
    name: '행사',
    categoryName: '문화',
    categoryGroupCode: '',
    addressName: '서울 마포구',
    roadAddressName: '서울 마포구 어딘가',
    phone: '',
    placeUrl: '',
    x: 126.92,
    y: 37.55,
    eventWindow: EventWindow(title: '겨울 축제', start: DateTime(2026, 12, 10), end: DateTime(2026, 12, 20), timeText: '매일 19:00~23:00'),
    imageUrl: 'https://example.com/poster.jpg',
    note: '행사에서 시작해요',
  )
  ..cafeKind = '동네'
  ..maxWalkMinutes = 15
  ..transportMode = TransportMode.transit
  ..reachRange = ReachRange.within30
  ..situation = '데이트'
  ..withWhomNote = '동호회 사람들'
  ..situationNote = '첫 데이트'
  ..budget = '2~3만원'
  ..dietaryNote = '고수 빼 주세요'
  ..courseSlots.addAll(['식사', '카페', '활동'])
  ..withWhom.addAll(['연인'])
  ..foodTypes.addAll(['한식', '일식'])
  ..dislikedFoods.addAll(['고기'])
  ..conditions.addAll(['식사:단체석', '주차'])
  ..otherConditions.addAll(['술집:왁자지껄'])
  ..activities.addAll(['전시'])
  ..priorities.addAll(['가성비'])
  ..avoidFactors.addAll(['웨이팅이 긴 곳'])
  ..dietaryRestrictions.addAll(['갑각류'])
  ..strictDietary.addAll(['갑각류']);

const _kakao = KakaoPlace(
  id: '123',
  name: '루멕',
  categoryName: '음식점 > 카페 > 커피전문점',
  addressName: '서울 중구 만리동2가 1',
  roadAddressName: '서울 중구 만리재로35길 44',
  phone: '02-318-1292',
  placeUrl: 'https://place.map.kakao.com/123',
  x: 126.965,
  y: 37.556,
  distance: 115,
  categoryGroupCode: 'CE7',
);

void main() {
  group('RestoreCodec: 저장했다 되돌려도 같은 값', () {
    test('코스 속 장소: 아이콘·색·사진·평점까지', () {
      final stop = _stop('소금집', '식사');
      final back = RestoreCodec.stopFrom(jsonDecode(jsonEncode(RestoreCodec.stop(stop))))!;
      expect(back.name, '소금집');
      expect(back.icon, Icons.restaurant);
      expect(back.color, const Color(0xFFE8734A));
      expect(back.x, stop.x);
      expect(back.y, stop.y);
      expect(back.photoUrl, stop.photoUrl);
      expect(back.rating, 4.4);
      expect(back.ratingCount, 321);
      expect(back.googlePlaceId, 'ChIJabc');
      expect(back.verified, stop.verified);
      expect(back.reason, stop.reason);
      expect(RestoreCodec.stop(back), RestoreCodec.stop(stop));
    });

    test('모르는 아이콘 번호면 칸 아이콘으로', () {
      final saved = RestoreCodec.stop(_stop('앤트러사이트', '카페'))..['icon'] = 1;
      expect(RestoreCodec.stopFrom(saved)!.icon, Icons.local_cafe);
    });

    test('추천 코스: 장소 순서·소개·안내·뺀 가게', () {
      final course = _course();
      final back = RestoreCodec.courseFrom(jsonDecode(jsonEncode(RestoreCodec.course(course))))!;
      expect([for (final s in back.stops) s.name], ['소금집', '앤트러사이트', '경의선숲길']);
      expect(back.headerTitle, course.headerTitle);
      expect(back.aiGenerated, isTrue);
      expect(back.notice, course.notice);
      expect(back.skippedPlaces, ['예전가게']);
      expect(RestoreCodec.course(back), RestoreCodec.course(course));
    });

    test('설문 답(코스 흐름) 전부', () {
      final flow = _flow();
      final saved = jsonDecode(jsonEncode(RestoreCodec.flow(flow)));
      final back = RestoreCodec.flowFrom(saved)!;
      expect(jsonEncode(RestoreCodec.flow(back)), jsonEncode(RestoreCodec.flow(flow)));
      expect(back.date, DateTime(2026, 12, 12));
      expect(back.startTime, const TimeOfDay(hour: 17, minute: 30));
      expect(back.transportMode, TransportMode.transit);
      expect(back.reachRange, ReachRange.within30);
      expect(back.startPlace!.eventWindow!.timeText, '매일 19:00~23:00');
      expect(back.walkLimit, flow.walkLimit);
      expect(back.activeConditions, flow.activeConditions);
    });

    test('날짜·시각, 후기 요약 기준, 카카오 가게', () {
      final when = ScheduleWhen(date: _day, startTime: const TimeOfDay(hour: 22, minute: 0), durationHours: 3, durationMinutes: 200);
      final whenBack = RestoreCodec.whenFrom(jsonDecode(jsonEncode(RestoreCodec.when(when))))!;
      expect(whenBack.summary, when.summary);
      expect(whenBack.totalMinutes, 200);

      const review = ReviewContext(withWhom: ['친구'], situation: '생일', conditions: ['카페:콘센트'], groupSessionId: 'g1');
      expect(RestoreCodec.reviewFrom(RestoreCodec.review(review)).signature, review.signature);

      final kakao = RestoreCodec.kakaoFrom(jsonDecode(jsonEncode(RestoreCodec.kakao(_kakao))))!;
      expect(RestoreCodec.kakao(kakao), RestoreCodec.kakao(_kakao));
    });

    test('이상한 값은 되돌리지 않는다', () {
      expect(RestoreCodec.stopFrom({'category': '식사'}), isNull);
      expect(RestoreCodec.courseFrom({'stops': []}), isNull);
      expect(RestoreCodec.flowFrom('x'), isNull);
      expect(RestoreCodec.whenFrom({'date': [2026, 12]}), isNull);
    });
  });

  group('ScreenRestore: 적고 꺼내기', () {
    late _MemoryStorage storage;
    var now = DateTime(2026, 12, 9, 14);

    setUp(() {
      storage = _MemoryStorage();
      now = DateTime(2026, 12, 9, 14);
      ScreenRestore.instance
        ..resetForTest()
        ..enabled = true
        ..storage = storage
        ..currentUid = (() => 'me')
        ..clock = (() => now);
    });

    tearDown(() {
      ScreenRestore.instance
        ..resetForTest()
        ..enabled = false;
    });

    String saved({String uid = 'me', int tab = 0, DateTime? at, List<SavedScreen>? screens}) => SavedScreens(
          uid: uid,
          tab: tab,
          at: at ?? now,
          screens: screens ?? const [SavedScreen('group', {'id': 'g1'})],
        ).encode();

    test('같은 탭 기록을 꺼내고 저장소는 비운다 (되살리다 문제가 생겨도 다음에 또 열리지 않게)', () {
      storage.session[ScreenRestore.storageKey] = saved(tab: 2);
      storage.local[ScreenRestore.storageKey] = saved();
      final out = ScreenRestore.instance.take(url: Uri.parse('https://course-80961.web.app/'))!;
      expect(out.tab, 2);
      expect(out.screens.single.kind, 'group');
      expect(storage.session, isEmpty);
      expect(storage.local, isEmpty);
    });

    test('탭 기록이 없으면 30분 안의 localStorage 기록만 (홈 화면에 추가한 앱이 다시 켜질 때)', () {
      storage.local[ScreenRestore.storageKey] = saved(at: now.subtract(const Duration(minutes: 20)));
      expect(ScreenRestore.instance.take(url: Uri.parse('https://x.app/')), isNotNull);

      storage.local[ScreenRestore.storageKey] = saved(at: now.subtract(const Duration(minutes: 40)));
      expect(ScreenRestore.instance.take(url: Uri.parse('https://x.app/')), isNull);
    });

    test('같은 탭 기록도 6시간이 지나면 되살리지 않는다', () {
      storage.session[ScreenRestore.storageKey] = saved(at: now.subtract(const Duration(hours: 7)));
      expect(ScreenRestore.instance.take(url: Uri.parse('https://x.app/')), isNull);
    });

    test('초대·받은 코스 링크로 열었으면 링크가 먼저다', () {
      for (final link in ['https://x.app/?invite=ABC123', 'https://x.app/?s=abcdefghijklmn', 'https://x.app/?c=abc']) {
        storage.session[ScreenRestore.storageKey] = saved();
        expect(ScreenRestore.instance.take(url: Uri.parse(link)), isNull, reason: link);
        expect(storage.session, isEmpty);
      }
    });

    test('홈 첫 탭뿐이면 되살릴 것이 없다', () {
      storage.session[ScreenRestore.storageKey] = saved(screens: const []);
      expect(ScreenRestore.instance.take(url: Uri.parse('https://x.app/')), isNull);
    });

    testWidgets('열린 장소 정보 화면을 적고, 닫으면 지운다', (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(navigatorKey: navigator, home: const Scaffold(body: Text('홈'))));
      navigator.currentState!.push(MaterialPageRoute(
        builder: (_) => PlaceDetailScreen(stop: _stop('소금집', '식사'), index: 1, reviewContext: const ReviewContext(situation: '데이트')),
      ));
      await tester.pumpAndSettle();

      ScreenRestore.instance.saveNow();
      var out = SavedScreens.decode(storage.session[ScreenRestore.storageKey])!;
      expect(out.uid, 'me');
      expect(out.screens.single.kind, 'place');
      expect(out.screens.single.data['index'], 1);
      expect((out.screens.single.data['stop'] as Map)['name'], '소금집');
      expect(storage.local[ScreenRestore.storageKey], storage.session[ScreenRestore.storageKey]);

      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      ScreenRestore.instance.saveNow();
      out = SavedScreens.decode(storage.session[ScreenRestore.storageKey])!;
      expect(out.screens, isEmpty);
      // 시험이 끝나며 화면을 치울 때 다시 적으려는 타이머가 남지 않게
      ScreenRestore.instance.enabled = false;
    });

    testWidgets('추천 코스 → 장소 정보를 같은 순서로 다시 쌓고, 고친 이름·날짜를 그대로 보여 준다', (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(navigatorKey: navigator, home: const Scaffold(body: Text('홈'))));

      final screens = [
        SavedScreen('course', {
          'flow': RestoreCodec.flow(_flow()),
          'alt': false,
          'course': RestoreCodec.course(_course()),
          'when': RestoreCodec.when(ScheduleWhen(date: _day, startTime: const TimeOfDay(hour: 19, minute: 0), durationHours: 4)),
          'title': '내가 바꾼 이름',
        }),
        SavedScreen('place', {
          'stop': RestoreCodec.stop(_stop('앤트러사이트', '카페')),
          'index': 1,
          'review': RestoreCodec.review(const ReviewContext(situation: '데이트')),
        }),
      ];
      final done = ScreenRestore.instance.restoring(() => ScreenRestorer.rebuild(navigator.currentState!, screens));
      await tester.pump();
      await done;
      await tester.pump(const Duration(milliseconds: 100));

      // 맨 위는 장소 정보, 그 아래 추천 코스
      expect(find.byType(PlaceDetailScreen), findsOneWidget);
      expect(find.text('앤트러사이트'), findsWidgets);
      expect(find.byType(ApiCourseRecommendScreen, skipOffstage: false), findsOneWidget);

      // 다시 쌓은 화면들이 다시 적힌다 (다음에 또 다시 열려도 돌아오게)
      final out = SavedScreens.decode(storage.session[ScreenRestore.storageKey])!;
      expect([for (final s in out.screens) s.kind], ['course', 'place']);
      expect(out.screens.first.data['title'], '내가 바꾼 이름');

      // 뒤로 가면 추천을 다시 받지 않고 그때 보던 코스
      navigator.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('내가 바꾼 이름'), findsOneWidget);
      expect(find.text('소금집'), findsWidgets);
      expect(find.text('12월 12일 (토) 19:00 ~ 23:00'), findsOneWidget);
      // 진행 화면(추천 기다리기)은 보이지 않는다
      expect(find.text('다시 추천'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      ScreenRestore.instance.enabled = false;
    });
  });
}

final _day = DateTime(2026, 12, 12);
