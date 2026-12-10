import 'package:course_app/models/models.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/screens/meeting_place_screen.dart';
import 'package:course_app/screens/place_search_screen.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/restore_codec.dart';
import 'package:course_app/services/ride_leg_service.dart';
import 'package:course_app/services/ride_legs.dart';
import 'package:course_app/services/solo_course_reasons.dart';
import 'package:course_app/services/store_search.dart';
import 'package:course_app/services/travel_time_service.dart';
import 'package:course_app/widgets/course_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-09 '정한 가게 + 나머지는 AI' (시안 '펼친 A안' + 이어지는 화면 ①~④):
/// 탐색에서 5~30km '다른 동네' 가게를 고르면 만나는 곳은 그대로 두고, 그 가게를 1번으로 탈것으로 간 뒤 근처를 걷는다.
/// 예: 배화여자대학교에서 만나 대림의 마시또마라농어카오위(약 11km)에서 먹고 카페·활동.

const _base = SelectedLocation(displayName: '배화여자대학교', address: '서울 종로구 필운대로1길 34', x: 126.9682, y: 37.5774);

KakaoPlace _store({String name = '마시또마라농어카오위', double x = 126.8982128, double y = 37.4933359, int distance = 11300}) =>
    KakaoPlace(
      id: 'google:abc',
      name: name,
      categoryName: '음식점 > 중국 음식점',
      addressName: '서울 영등포구 대림동 1066-3',
      roadAddressName: '서울 영등포구 디지털로 471',
      phone: '',
      placeUrl: '',
      x: x,
      y: y,
      distance: distance,
      categoryGroupCode: 'FD6',
    );

StartPlace _startOf(KakaoPlace p, {bool away = true}) => StartPlace(
      id: p.id,
      name: p.name,
      categoryName: p.categoryName,
      categoryGroupCode: p.categoryGroupCode,
      addressName: p.addressName,
      roadAddressName: p.roadAddressName,
      phone: p.phone,
      placeUrl: p.placeUrl,
      x: p.x,
      y: p.y,
      away: away,
    );

CourseFlowData _awayFlow({TransportMode mode = TransportMode.transit}) => CourseFlowData(mode: FlowMode.solo)
  ..meetingLocation = _base
  ..date = DateTime(2026, 12, 12)
  ..startTime = const TimeOfDay(hour: 12, minute: 0)
  ..durationHours = 5
  ..transportMode = mode
  ..startPlace = _startOf(_store());

GoogleFoundPlace _google({
  String id = 'g1',
  String name = '마시또 마라농어카오위',
  String primaryType = 'chinese_restaurant',
  String label = '중국 음식점',
  List<String> types = const ['chinese_restaurant', 'restaurant', 'food'],
  double lat = 37.4933359,
  double lng = 126.8982128,
}) =>
    GoogleFoundPlace(
      id: id,
      name: name,
      address: '대한민국 서울특별시 영등포구 대림동 1066-3',
      lat: lat,
      lng: lng,
      primaryType: primaryType,
      typeLabel: label,
      types: types,
      googleMapsUri: '',
    );

void main() {
  group('가게 찾기 도우미', () {
    test('지도 공유 링크에서 좌표(경도, 위도)를 읽는다', () {
      expect(
        StoreSearch.coordsFromLink(
            'https://map.naver.com/p/entry/place/2039356558?lng=126.8982128&lat=37.4933359&placePath=%2Fhome&entry=plt'),
        (126.8982128, 37.4933359),
      );
      expect(
        StoreSearch.coordsFromLink('https://www.google.com/maps/place/x/@37.49,126.89,17z/data=!3m1!4b1!3d37.4933!4d126.8982'),
        (126.8982, 37.4933),
      );
      expect(StoreSearch.coordsFromLink('https://www.google.com/maps/@37.5,126.9,15z'), (126.9, 37.5));
      expect(StoreSearch.coordsFromLink('https://map.kakao.com/link/map/마시또,37.4933,126.8982'), (126.8982, 37.4933));
      // 한국 밖·좌표 없는 글
      expect(StoreSearch.coordsFromLink('https://maps.google.com/?lat=40.7&lng=-74.0'), isNull);
      expect(StoreSearch.coordsFromLink('서울 영등포구 디지털로 471'), isNull);
      // 한글이 섞인 공유 글 (Uri.decodeFull이 받지 않는다)
      expect(
        StoreSearch.coordsFromLink('[네이버 지도]\n마시또\nhttps://map.naver.com/p?lng=126.8982&lat=37.4933'),
        (126.8982, 37.4933),
      );
    });

    test('링크인지, 공유 글 속 링크', () {
      expect(StoreSearch.isLink('https://naver.me/abc'), isTrue);
      expect(StoreSearch.isLink('서울 영등포구 디지털로 471'), isFalse);
      expect(StoreSearch.linkIn('[네이버 지도]\n마시또\n서울 영등포구\nhttps://naver.me/x1y2'), 'https://naver.me/x1y2');
    });

    test('같은 가게: 150m 안이고 이름이 겹치면', () {
      final a = _store(name: '마시또마라농어카오위');
      expect(StoreSearch.sameStore(a, _store(name: '마시또 마라농어카오위 대림점')), isTrue);
      expect(StoreSearch.sameStore(a, _store(name: '마시또', y: 37.4963)), isFalse); // 330m
      expect(StoreSearch.sameStore(a, _store(name: '대림양꼬치')), isFalse);
    });

    test("동네: 근처는 '동', 다른 동네는 '구 동'", () {
      expect(StoreSearch.areaOf(_store(), far: true), '영등포구 대림동');
      expect(StoreSearch.areaOf(_store(), far: false), '대림동');
    });

    test('구글 종류 → 업종·묶음 코드 (칸 판정에 쓴다)', () {
      expect(StoreSearch.categoryOf(_google()), ('음식점 > 중국 음식점', 'FD6'));
      expect(
        StoreSearch.categoryOf(_google(primaryType: 'cafe', label: '카페', types: const ['cafe', 'food'])),
        ('음식점 > 카페 > 카페', 'CE7'),
      );
      expect(StoreSearch.categoryOf(_google(primaryType: 'pub', label: '펍', types: const ['pub', 'bar'])), ('음식점 > 술집 > 펍', 'FD6'));
      expect(StoreSearch.categoryOf(_google(primaryType: 'museum', label: '박물관', types: const ['museum'])), ('박물관', ''));
    });

    test('구글에서 찾은 곳 → 앱 장소: 기준 위치에서 거리, 주소 앞 대한민국은 뺀다', () {
      final p = StoreSearch.fromGoogle(_google(), from: _base);
      expect(p.id, 'google:g1');
      expect(StoreSearch.isFromGoogle(p), isTrue);
      expect(p.placeUrl, '');
      expect(p.addressName, '서울특별시 영등포구 대림동 1066-3');
      expect(p.distance, inInclusiveRange(10000, 13000));
      expect(CourseApiService.fitsSlot(p, '식사'), isTrue);
    });

    test('직접 넣은 가게: 고른 칸으로 업종을 정한다', () {
      const address = KakaoAddress(addressName: '서울 영등포구 대림동 1066-3', roadAddressName: '', x: 126.8982, y: 37.4933);
      expect(StoreSearch.manual(name: '카오위', slot: '식사', address: address).categoryGroupCode, 'FD6');
      expect(StoreSearch.manual(name: '카오위', slot: '카페', address: address).categoryGroupCode, 'CE7');
      final bar = StoreSearch.manual(name: '카오위', slot: '술집', address: address, from: _base);
      expect(bar.categoryName, '음식점 > 술집');
      expect(bar.id, startsWith(StoreSearch.manualPrefix));
      expect(bar.distance, greaterThan(10000));
    });
  });

  group('약속 정보', () {
    test('다른 동네 가게가 걸어서 20분 넘게 멀면 탈것으로 가고, 장소 사이는 고른 걷는 시간', () {
      final data = _awayFlow();
      expect(data.walkToAwayStart, greaterThan(TransportRules.walkToStartMaxMinutes));
      expect(data.awayStartNeedsRide, isTrue);
      expect(data.ridesToStart, isTrue);
      expect(data.walkLimit, data.maxWalkMinutes);
    });

    test('걷기만·다른 동네가 아닌 가게·만나는 곳을 가게 앞으로 옮긴 약속은 그대로', () {
      expect((_awayFlow(mode: TransportMode.walk)).ridesToStart, isFalse);
      final near = _awayFlow()..startPlace = _startOf(_store(), away: false);
      expect(near.walkToAwayStart, isNull);
      expect(near.ridesToStart, isFalse);
      expect(near.walkLimit, TransportRules.walkLimit());
      final moved = _awayFlow()
        ..meetingLocation = const SelectedLocation(displayName: '대림역', address: '', x: 126.8951, y: 37.4925);
      expect(moved.ridesToStart, isFalse);
    });

    test('다른 동네 가게 표시는 되살릴 때도 남는다', () {
      final map = RestoreCodec.startPlaceMap(_startOf(_store()));
      expect(map['away'], isTrue);
      expect(RestoreCodec.startPlaceFromMap(map)?.away, isTrue);
      expect(RestoreCodec.startPlaceFromMap(RestoreCodec.startPlaceMap(_startOf(_store(), away: false)))?.away, isFalse);
    });

    test('1번 칸은 가게 종류로 (카페 → 술집 → 식사, 아니면 활동)', () {
      expect(CourseApiService.slotForStart(_startOf(_store())), '식사');
    });
  });

  group('코스 엔진 규칙', () {
    test('가게까지 탈것으로 가면 장소 사이 탈것 칸·한강공원 탈것은 없다 (한 코스에 한 번)', () {
      expect(CourseApiService.rideSlotFor(_awayFlow(), ['식사', '카페', '활동']), isNull);
      final plain = _awayFlow()..startPlace = null;
      expect(CourseApiService.rideSlotFor(plain, ['식사', '카페', '활동']), '활동');
    });

    test('1번 앞을 타고 가는 시간만큼 비우고, 끝나는 시각은 그대로', () {
      final api = CourseApiService();
      final data = _awayFlow();
      expect(
        api.timeSlotsFor(data, ['식사', '카페', '활동'], lead: 60),
        ['13:00 ~ 14:35', '14:45 ~ 15:40', '15:40 ~ 17:00'],
      );
      // 비울 시간을 주지 않으면 고른 가게까지 가는 시간([RideLegs.awayLead])을 쓴다 (2026-12-10)
      expect(
        api.timeSlotsFor(data, ['식사', '카페', '활동']),
        api.timeSlotsFor(data, ['식사', '카페', '활동'], lead: RideLegs.awayLead(data)),
      );
    });

    test('비울 시간: 1번이 멀 때만 (만나는 곳 근처로 바꾸면 0)', () {
      final data = _awayFlow();
      final lead = RideLegs.startLeadMinutes(data, (_store().x, _store().y));
      expect(lead, greaterThanOrEqualTo(30));
      expect(lead % 5, 0);
      expect(RideLegs.startLeadMinutes(data, (126.9690, 37.5780)), 0);
      expect(RideLegs.startLeadMinutes(_awayFlow(mode: TransportMode.walk), (_store().x, _store().y)), 0);
      expect(RideLegs.meetAt(data), DateTime(2026, 12, 12, 12));
    });

    test('1번이 탈것이면 장소 사이는 걷는다', () {
      const times = ['13:00 ~ 14:20', '14:30 ~ 15:20'];
      final far = [(126.8982, 37.4933), (126.9300, 37.4933)]; // 2.8km
      expect(
        RideLegs.withRides(mode: TransportMode.transit, walkLimit: 15, coords: far, times: times, startRide: true),
        times,
      );
      expect(
        RideLegs.withRides(mode: TransportMode.transit, walkLimit: 15, coords: far, times: times),
        isNot(times),
      );
    });

    test("안내 한 줄과 'AI가 이렇게 짠 이유' 띠, 1번 '고른 곳' 배지", () {
      final line = CourseApiService.awayStartNotice(_awayFlow(), '마시또마라농어카오위', ['카페', '활동']);
      expect(line, '마시또마라농어카오위까지는 대중교통으로 가고, 카페·활동은 그 근처에서 걸어서 갈 곳으로 골랐어요');
      expect(
        CourseApiService.awayStartNotice(_awayFlow(mode: TransportMode.taxi), '카오위', ['카페']),
        '카오위까지는 택시로 가고, 카페는 그 근처에서 걸어서 갈 곳으로 골랐어요',
      );

      CourseStop stop(String name, String category) => CourseStop(
            category: category,
            timeRange: '13:00 ~ 14:20',
            name: name,
            info: '',
            icon: Icons.place,
            color: Colors.orange,
          );
      final course = RecommendedCourse(
        headerTitle: '대림 마라 생선구이 코스',
        estimatedDuration: '5시간',
        detail: const PlaceDetail(
          category: '',
          rating: 0,
          reviewCount: 0,
          description: '',
          hours: '',
          menu: '',
          priceRange: '',
          facility: '',
          icon: Icons.place,
          color: Colors.white,
        ),
        detailStopIndex: -1,
        stops: [stop('마시또마라농어카오위', '식사'), stop('대림 카페', '카페'), stop('대림 공방', '활동')],
        summary: '',
        notice: line,
      );
      final reasons = SoloCourseReasons.reasonsOf(course);
      expect(SoloCourseReasons.preview(course, reasons), '고른 가게 근처에서 카페·활동을 골랐어요');
      final badges = SoloCourseReasons.badgesFor(course.stops, reasons, const []);
      expect(badges[0], [(label: '고른 곳', warn: true)]);
      expect(badges[1], isEmpty);
    });
  });

  group('화면', () {
    Future<void> openSearch(
      WidgetTester tester, {
      required List<KakaoPlace> near,
      required List<KakaoPlace> far,
      List<KakaoPlace> google = const [],
    }) async {
      tester.view.physicalSize = const Size(390 * 3, 1000 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: PlaceSearchScreen(
          query: '카오위',
          here: _base,
          keep: (_) => true,
          onStartCourse: (_) {},
          onShowPlace: (_) {},
          onOpenMap: (_) {},
          search: (q, h) async => near,
          searchFar: (q, h) async => far,
          searchGoogle: (q, h) async => google,
          lookup: (p) async => null,
          recentPosts: (p) async => 0,
          clock: () => DateTime(2026, 12, 12, 11),
        ),
      ));
      await tester.pumpAndSettle();
    }

    KakaoPlace nearby(String name, int distance) => KakaoPlace(
          id: name,
          name: name,
          categoryName: '음식점 > 중식',
          addressName: '서울 종로구 필운동 1',
          roadAddressName: '',
          phone: '',
          placeUrl: '',
          x: 126.9682,
          y: 37.5774,
          distance: distance,
          categoryGroupCode: 'FD6',
        );

    testWidgets("근처 아래에 '다른 동네'를 버튼 없이 펼치고, 맨 아래 구글 찾기 → 직접 넣기", (tester) async {
      await openSearch(
        tester,
        near: [nearby('카오위 종로', 800)],
        far: [_store(distance: 11300), _store(name: '카오위 신림', distance: 9800)],
        google: [StoreSearch.fromGoogle(_google(id: 'g2', name: '카오위 구로', lat: 37.4950, lng: 126.8870), from: _base)],
      );
      expect(find.text('다른 동네'), findsOneWidget);
      expect(find.text('5~30km · 2곳'), findsOneWidget);
      expect(find.textContaining('주변 1곳 · 다른 동네 2곳'), findsOneWidget);
      expect(find.textContaining('영등포구 대림동'), findsWidgets);

      await tester.ensureVisible(find.text('찾는 가게가 없나요?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('찾는 가게가 없나요?'));
      await tester.pumpAndSettle();
      expect(find.text('카오위 구로'), findsOneWidget);
      expect(find.text('구글 지도에서 찾은 곳도 넣었어요'), findsOneWidget);
      expect(find.text('5~30km · 3곳'), findsOneWidget);
      await tester.ensureVisible(find.text('구글에도 없나요?'));
      expect(find.text('지도 링크·주소로 직접 넣기'), findsOneWidget);
    });

    testWidgets('카카오에 없으면 구글에서 바로 찾아 다른 동네에 넣는다', (tester) async {
      await openSearch(
        tester,
        near: const [],
        far: const [],
        google: [StoreSearch.fromGoogle(_google(), from: _base)],
      );
      expect(find.text('마시또 마라농어카오위'), findsOneWidget);
      expect(find.text('다른 동네'), findsOneWidget);
      expect(find.text('카카오 지도엔 없어서 구글 지도에서 찾았어요'), findsOneWidget);
    });

    testWidgets("어디서 만나요: 고른 가게 카드, 탈것이 기본이고 '걷기만'은 못 고른다", (tester) async {
      tester.view.physicalSize = const Size(390 * 3, 1000 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final data = _awayFlow(mode: TransportMode.walk);
      await tester.pumpWidget(MaterialApp(
        home: MeetingPlaceScreen(
          data: data,
          stepIndex: 2,
          stepTotal: 6,
          rideLegService: RideLegService(travel: TravelTimeService(apiKey: '')),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('만난 다음 고른 가게로 함께 가요'), findsOneWidget);
      expect(find.text('1번 식사 · 고른 가게'), findsOneWidget);
      expect(find.text('마시또마라농어카오위'), findsOneWidget);
      expect(find.textContaining('영등포구 대림동 · 여기서 '), findsOneWidget);
      // 낱말 단위로 줄을 바꾸려고 글자 사이에 보이지 않는 이음표(U+2060)를 넣는다
      expect(
        find.byWidgetPredicate((w) =>
            w is Text && w.data?.replaceAll('\u2060', '') == '가게가 멀어서 가게까지는 대중교통으로 가고, 그다음부터는 걸어서 다녀요'),
        findsOneWidget,
      );

      await tester.tap(find.text('걷기만'));
      await tester.pump();
      expect(find.text('고른 가게가 멀어서 걸어서만 다닐 수는 없어요'), findsOneWidget);
    });

    testWidgets("추천 코스 맨 위: '○○에서 만나요 · 12:00'", (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: CourseMeetRow(place: '배화여자대학교', time: '12:00')),
      ));
      expect(find.text('배화여자대학교에서 만나요 · 12:00'), findsOneWidget);
    });
  });
}
