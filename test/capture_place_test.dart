import 'dart:typed_data';

import 'package:course_app/models/models.dart';
import 'package:course_app/screens/ai_place_screen.dart';
import 'package:course_app/services/ai_place_search_service.dart';
import 'package:course_app/services/capture_place_service.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/place_info_service.dart';
import 'package:course_app/widgets/course_mode_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-07 캡처로 장소 찾기 (docs/specs/capture_place.md)
KakaoPlace _place(
  String id,
  String name, {
  String category = '음식점 > 카페',
  String address = '서울 성동구 성수동1가 1',
  int distance = 0,
}) =>
    KakaoPlace(
      id: id,
      name: name,
      categoryName: category,
      addressName: address,
      roadAddressName: '',
      phone: '',
      placeUrl: 'https://place.map.kakao.com/$id',
      x: 127.05,
      y: 37.54,
      distance: distance,
      categoryGroupCode: 'CE7',
    );

final _seongsu = _place('1', '어니언 성수', distance: 900);
final _anguk = _place('2', '어니언 안국', address: '서울 종로구 계동 1', distance: 300);
final _mia = _place('3', '어니언 미아', address: '서울 강북구 미아동 1', distance: 5000);
final _ring = _place('4', '어니언링 치킨', category: '음식점 > 치킨', address: '서울 성동구 성수동2가 1', distance: 100);

/// 검색어 → 결과 (기록도 남긴다)
class _FakeKakao extends KakaoLocalService {
  final Map<String, List<KakaoPlace>> byQuery;
  final queries = <String>[];
  final Set<String> failing;

  _FakeKakao(this.byQuery, {this.failing = const {}});

  @override
  Future<List<KakaoPlace>> searchKeyword(String query, {int size = 15, double? x, double? y, int? radius}) async {
    queries.add(query);
    if (failing.contains(query)) throw Exception('끊김');
    return byQuery[query] ?? const [];
  }
}

class _FakePlaceInfo extends PlaceInfoService {
  final Map<String, GooglePlace?> byName;

  _FakePlaceInfo([this.byName = const {}]);

  @override
  Future<Map<String, GooglePlace?>> lookupAll(List<KakaoPlace> places) async => {
        for (final p in places) PlaceInfoService.keyOf(p): byName[p.name],
      };
}

GooglePlace _google(String name, String status) => GooglePlace(
      id: 'g-$name',
      name: name,
      address: '',
      lat: 0,
      lng: 0,
      rating: 4.5,
      userRatingCount: 100,
      primaryType: 'cafe',
      googleMapsUri: '',
      photoNames: const [],
      businessStatus: status,
    );

/// 1×1 PNG
final _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

CapturePlaceService _service(
  List<CaptureRead>? reads,
  Map<String, List<KakaoPlace>> kakao, {
  Map<String, GooglePlace?> google = const {},
}) =>
    CapturePlaceService(
      kakao: _FakeKakao(kakao),
      placeInfo: _FakePlaceInfo(google),
      reader: (bytes, mime) async => reads,
    );

void main() {
  group('사진 형식', () {
    test('PNG·JPEG·WEBP·HEIC는 읽고 나머지는 아니다', () {
      expect(CapturePlaceService.mimeOf(_png), 'image/png');
      expect(CapturePlaceService.mimeOf(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0])), 'image/jpeg');
      expect(CapturePlaceService.mimeOf(Uint8List.fromList([...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBP'.codeUnits])),
          'image/webp');
      expect(CapturePlaceService.mimeOf(Uint8List.fromList([0, 0, 0, 24, ...'ftyp'.codeUnits, ...'heic'.codeUnits])),
          'image/heic');
      expect(CapturePlaceService.mimeOf(Uint8List.fromList([0, 0, 0, 24, ...'ftyp'.codeUnits, ...'mif1'.codeUnits])),
          'image/heif');
      expect(CapturePlaceService.mimeOf(Uint8List.fromList('GIF89a'.codeUnits)), isNull);
      expect(CapturePlaceService.mimeOf(Uint8List.fromList([0x89, 0x50])), isNull);
      expect(CapturePlaceService.mimeOf(Uint8List(0)), isNull);
    });
  });

  group('AI 답 읽기', () {
    test('해시태그·흔한 말·너무 긴 이름·겹치는 가게는 빼고 3곳까지', () {
      final reads = CapturePlaceService.parse({
        'places': [
          {'name': '#성수카페'},
          {'name': '맛집'},
          {'name': '카 페'},
          {'name': '어니언', 'branch': '성수점', 'aliases': ['ONION', '어니언', 'x'], 'area': '성수동', 'evidence': '게시물 위치 태그'},
          {'name': '어니언 ', 'branch': '성수점'},
          {'name': '가' * 41},
          'x',
          {'name': '대림창고', 'category': '카페'},
          {'name': '자연도소금빵'},
          {'name': '네 번째'},
        ],
      });
      expect([for (final r in reads) r.label], ['어니언 성수점', '대림창고', '자연도소금빵']);
      expect(reads.first.aliases, ['ONION']);
      expect(reads.first.area, '성수동');
      expect(reads.first.evidence, '게시물 위치 태그');
      expect(reads[1].category, '카페');
      expect(CapturePlaceService.parse({}), isEmpty);
      expect(CapturePlaceService.parse({'places': 'x'}), isEmpty);
    });
  });

  group('같은 가게인지', () {
    const read = CaptureRead(name: '어니언', branch: '성수점', area: '성수동', category: '카페');

    test('이름이 맞아야 하고, 지점·동네·종류가 맞으면 더 높다', () {
      expect(CapturePlaceService.score(read, _seongsu), closeTo(2.5 + 1.5 + 1 + 0.3, 0.001));
      expect(CapturePlaceService.score(read, _anguk), closeTo(2.5 + 0.3, 0.001));
      // 이름 앞부분은 같지만 지점은 주소에만(+0.5), 종류가 안 맞다
      expect(CapturePlaceService.score(read, _ring), closeTo(2.5 + 0.5 + 1, 0.001));
      expect(CapturePlaceService.score(read, _place('9', '성수 베이커리')), 0); // 동네만 같으면 다른 가게
      // 이름 비교: 같음 3, 들어 있음 2, 거꾸로 들어 있음 1.5
      expect(CapturePlaceService.score(const CaptureRead(name: '대림창고'), _place('5', '대림창고', address: '')), 3);
      expect(CapturePlaceService.score(const CaptureRead(name: '대림창고'), _place('6', '성수 대림창고', address: '')), 2);
      expect(CapturePlaceService.score(const CaptureRead(name: '카페 대림창고 성수'), _place('7', '대림창고', address: '')), 1.5);
      // 지점이 주소에만 있으면 조금
      expect(
        CapturePlaceService.score(const CaptureRead(name: '어니언', branch: '성수점'), _place('8', '어니언', address: '서울 성동구 성수동1가')),
        closeTo(3 + 0.5, 0.001),
      );
    });

    test('카카오 이름 앞에 붙은 동네는 떼고 비교한다 (2026-12-07 기기 확인: 블로그의 "대림창고 갤러리")', () {
      const read = CaptureRead(name: '대림창고', area: '성수동', category: '갤러리');
      final gallery = _place('11', '성수동대림창고갤러리',
          category: '음식점 > 카페 > 테마카페 > 갤러리카페', address: '서울 성동구 성수동2가 322-32');
      final bar = _place('12', '대림창고 다이닝&바', category: '음식점 > 술집 > 호프,요리주점', address: '서울 성동구 성수동2가 322-32');
      // 앞에 붙은 '성수동'을 떼면 '대림창고갤러리'라 앞부분이 같다(2.5) + 동네 + 종류
      expect(CapturePlaceService.score(read, gallery), closeTo(2.5 + 1 + 0.3, 0.001));
      expect(CapturePlaceService.score(read, bar), closeTo(2.5 + 1, 0.001));
      // 주소의 동네가 아니면 떼지 않는다: 이름은 '들어 있음'(2), 이름에 적힌 '성수동'으로 동네 +1
      expect(
        CapturePlaceService.score(read, _place('13', '성수동대림창고갤러리', category: '음식점 > 카페', address: '서울 마포구 연남동 1')),
        2 + 1,
      );
    });

    test('가게 이름 안의 동네 이름은 동네 점수로 치지 않는다 (연남토마 강남점)', () {
      const read = CaptureRead(name: '연남토마', area: '연남동');
      final gangnam = _place('14', '연남토마 강남점', address: '서울 강남구 역삼동 811-14');
      final yeonnam = _place('15', '연남토마 연남점', address: '서울 마포구 연남동 1');
      expect(CapturePlaceService.score(read, gangnam), 2.5);
      expect(CapturePlaceService.score(read, yeonnam), 2.5 + 1);
      // 지점도 같은 방식: 연남점을 찾는데 다른 지점이 브랜드 이름의 '연남'으로 점수를 받지 않는다
      const branchRead = CaptureRead(name: '연남토마', branch: '연남점');
      expect(CapturePlaceService.score(branchRead, gangnam), 2.5);
      expect(CapturePlaceService.score(branchRead, yeonnam), 3 + 1.5);
    });

    test('영어 이름은 한글 표기로도 맞춘다', () {
      const english = CaptureRead(name: 'ONION', aliases: ['어니언'], branch: '성수점');
      expect(CapturePlaceService.score(english, _seongsu), closeTo(2.5 + 1.5, 0.001));
      expect(CapturePlaceService.score(const CaptureRead(name: 'ONION'), _seongsu), 0);
    });

    test('카카오에서 찾기: 지점이 분명하면 한 곳', () async {
      final kakao = _FakeKakao({
        '어니언 성수점': [_seongsu, _anguk],
        '성수동 어니언': [_seongsu, _ring],
        '어니언': [_anguk, _seongsu, _mia, _ring],
      });
      final service = CapturePlaceService(kakao: kakao, placeInfo: _FakePlaceInfo(), reader: (_, __) async => null);
      final found = await service.match(read, keep: (_) => true);
      expect(found.map((p) => p.name), ['어니언 성수']);
      expect(kakao.queries, ['어니언 성수점', '성수동 어니언', '어니언']);
    });

    test('지점을 모르면 같은 이름 가게를 가까운 순으로 3곳까지, 탐색에서 빼는 곳은 빼고', () async {
      final kakao = _FakeKakao({
        '어니언': [_mia, _seongsu, _anguk, _ring],
      });
      final service = CapturePlaceService(kakao: kakao, placeInfo: _FakePlaceInfo(), reader: (_, __) async => null);
      final found = await service.match(const CaptureRead(name: '어니언', category: '카페'), keep: (p) => p.id != '3');
      expect(found.map((p) => p.name), ['어니언 안국', '어니언 성수']);
    });

    test('검색이 실패해도 다른 검색어로 찾는다', () async {
      final kakao = _FakeKakao({'어니언': [_seongsu]}, failing: {'어니언 성수점'});
      final service = CapturePlaceService(kakao: kakao, placeInfo: _FakePlaceInfo(), reader: (_, __) async => null);
      expect((await service.match(const CaptureRead(name: '어니언', branch: '성수점'), keep: (_) => true)).single.name,
          '어니언 성수');
    });
  });

  group('캡처 → 가게', () {
    test('한 곳을 찾으면 그곳과 읽은 곳(카드 한 줄)', () async {
      final answer = await _service(
        const [CaptureRead(name: '어니언', branch: '성수점', area: '성수동', evidence: '게시물 위치 태그')],
        {'어니언 성수점': [_seongsu, _anguk]},
      ).find(_png, keep: (_) => true);
      expect(answer.reply, '캡처 속 가게는 이곳 같아요.');
      expect(answer.areaName, '성수동');
      expect(answer.conditions, ['어니언 성수점']);
      expect(answer.places.single.place.name, '어니언 성수');
      expect(answer.places.single.reason, '캡처 속 "어니언 성수점" (게시물 위치 태그)');
      expect(answer.wantsCourse, isFalse);
    });

    test('지점이 여러 곳이면 확인해 달라고, 여러 동네에 흩어져 있으면 동네는 비운다', () async {
      final answer = await _service(
        const [CaptureRead(name: '어니언', category: '카페')],
        {'어니언': [_seongsu, _anguk]},
      ).find(_png, keep: (_) => true);
      expect(answer.reply, '"어니언" 지점이 여러 곳이에요. 캡처 속 지점이 맞는지 확인해 주세요.');
      expect(answer.places.length, 2);
      expect(answer.places.first.place, _anguk); // 가까운 안국점이 먼저
      expect(answer.places.first.reason, endsWith('지점이 여러 곳이라 주소를 확인해 주세요'));
      // 안국(계동)·성수(성수동1가) 중 한 동네를 고르면 틀린 칩이 되니 비운다 (2026-12-07 기기 확인)
      expect(answer.areaName, '');
    });

    test('사진에 동네가 없어도 찾은 곳이 한 동네면 그 동네', () async {
      final answer = await _service(
        const [CaptureRead(name: '어니언', branch: '안국점')],
        {'어니언 안국점': [_anguk]},
      ).find(_png, keep: (_) => true);
      expect(answer.places.single.place, _anguk);
      expect(answer.areaName, '계동');
    });

    test('여러 가게를 읽으면 찾은 것만, 못 찾은 것과 폐업은 알린다', () async {
      final answer = await _service(
        const [CaptureRead(name: '대림창고'), CaptureRead(name: '없는가게'), CaptureRead(name: '어니언', branch: '성수점')],
        {
          '대림창고': [_place('5', '대림창고')],
          '어니언 성수점': [_seongsu],
        },
        google: {'대림창고': _google('대림창고', 'CLOSED_PERMANENTLY')},
      ).find(_png, keep: (_) => true);
      expect(answer.places.map((p) => p.place.name), ['어니언 성수']);
      expect(answer.reply, '캡처 속 가게는 이곳 같아요. ("없는가게"는 카카오맵에서 찾지 못했어요) (대림창고는 폐업으로 나와서 뺐어요)');
    });

    test('실패는 이유를 알려 준다', () async {
      Future<String> fail(CapturePlaceService s, [Uint8List? bytes]) async {
        try {
          await s.find(bytes ?? _png, keep: (_) => true);
          return '실패 안 함';
        } on AiPlaceException catch (e) {
          return e.message;
        }
      }

      expect(await fail(_service(const [], {}), Uint8List.fromList('GIF89a'.codeUnits)),
          '이 사진 형식은 읽을 수 없어요. 화면 캡처(PNG·JPG)로 다시 골라 주세요.');
      expect(await fail(_service(null, {})), '지금은 AI가 사진을 읽지 못했어요. 잠시 후 다시 해 주세요.');
      expect(await fail(_service(const [], {})), '사진에서 가게 이름을 찾지 못했어요. 가게 이름이 보이게 캡처해서 다시 골라 주세요.');
      expect(await fail(_service(const [CaptureRead(name: '없는가게')], {})),
          '사진에서 "없는가게"를 읽었는데 카카오맵에서 찾지 못했어요. 가게 이름으로 검색해 보세요.');
      expect(await fail(_service(const [CaptureRead(name: '어니언', branch: '성수점')], {'어니언 성수점': [_seongsu]},
              google: {'어니언 성수': _google('어니언 성수', 'CLOSED_PERMANENTLY')})),
          '캡처 속 어니언 성수는 폐업한 것으로 나와요.');
    });
  });

  group('AI 장소 찾기 화면', () {
    Future<(_FakeSearch, List<String>)> open(
      WidgetTester tester, {
      required Future<Uint8List?> Function() pick,
      required CapturePlaceService capture,
      SelectedLocation? here,
    }) async {
      tester.view.physicalSize = const Size(411 * 3, 1600 * 3);
      addTearDown(tester.view.reset);
      final search = _FakeSearch();
      final started = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: AiPlaceScreen(
          here: here,
          keep: (_) => true,
          onStartCourse: (p) => started.add(p.name),
          onShowPlace: (_) {},
          onOpenMap: (_) {},
          service: search,
          startWithPhoto: true,
          captureService: capture,
          pickImage: pick,
        ),
      ));
      await tester.pumpAndSettle();
      return (search, started);
    }

    testWidgets('열자마자 캡처를 고르고, 찾은 가게 카드에서 코스로 잇고, 이어서 물으면 찾은 곳 근처로', (tester) async {
      final (search, started) = await open(
        tester,
        pick: () async => _png,
        capture: _service(
          const [CaptureRead(name: '어니언', branch: '성수점', area: '성수동', evidence: '게시물 위치 태그')],
          {'어니언 성수점': [_seongsu]},
        ),
      );
      expect(find.text('캡처한 화면에서 가게를 찾아 줘'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is Image && w.semanticLabel == '고른 캡처'), findsOneWidget);
      expect(find.text('캡처 속 가게는 이곳 같아요.'), findsOneWidget);
      expect(find.text('어니언 성수점'), findsOneWidget); // 읽은 이름 칩
      expect(find.text('어니언 성수'), findsOneWidget);
      expect(find.text('캡처 속 "어니언 성수점" (게시물 위치 태그)'), findsOneWidget);

      await tester.tap(find.text(startCourseHereLabel));
      expect(started, ['어니언 성수']);

      await tester.enterText(find.byType(TextField), '이 근처 술집도');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(search.calls.single.$1, '이 근처 술집도');
      expect(search.calls.single.$2, ['성수동 어니언 성수 근처']);
    });

    testWidgets('고르다 닫으면 안내와 [캡처 고르기], 실패하면 이유', (tester) async {
      var picks = 0;
      await open(
        tester,
        pick: () async => picks++ == 0 ? null : _png,
        capture: _service(const [], {}),
      );
      expect(find.text('인스타·블로그·지도 앱에서 캡처한 화면을 고르면 사진 속 가게를 찾아 드려요.'), findsOneWidget);
      await tester.tap(find.text('캡처 고르기'));
      await tester.pumpAndSettle();
      expect(find.text('사진에서 가게 이름을 찾지 못했어요. 가게 이름이 보이게 캡처해서 다시 골라 주세요.'), findsOneWidget);
      expect(find.text('캡처 고르기'), findsNothing);
      // 2026-12-09: 입력칸 옆 사진 버튼은 뺐다 (탐색 탭에서 캡처로 찾기를 없앰)
      expect(find.byTooltip('캡처로 찾기'), findsNothing);
    });

    testWidgets('거리는 사진 속 동네가 아니라 지금 기준 위치에서 잰 거리로 보여 준다', (tester) async {
      // 탐색 탭 기준 위치는 성수역인데 캡처는 계동 가게: 카카오 거리는 성수역에서 잰 것
      await open(
        tester,
        here: const SelectedLocation(displayName: '성수역', address: '서울 성동구 성수동2가', x: 127.056, y: 37.5446),
        pick: () async => _png,
        capture: _service(
          const [CaptureRead(name: '어니언', branch: '안국점', area: '계동')],
          {'어니언 안국점': [_anguk]},
        ),
      );
      expect(find.text('어니언 안국'), findsOneWidget);
      expect(find.text('계동'), findsOneWidget); // 사진 속 동네 칩은 그대로
      expect(find.text('성수역에서 300m'), findsOneWidget);
      expect(find.text('계동에서 300m'), findsNothing);
    });

    testWidgets('사진을 못 열면 알린다', (tester) async {
      await open(tester, pick: () async => throw Exception('권한 없음'), capture: _service(const [], {}));
      expect(find.text('사진을 열지 못했어요. 다시 골라 주세요.'), findsOneWidget);
    });
  });
}

class _FakeSearch extends AiPlaceSearchService {
  final calls = <(String, List<String>)>[];

  @override
  Future<AiPlaceAnswer> ask(
    String request, {
    List<String> earlier = const [],
    SelectedLocation? here,
    required bool Function(KakaoPlace place) keep,
    Set<String> exclude = const {},
  }) async {
    calls.add((request, earlier));
    return AiPlaceAnswer(
      reply: '성수동 술집이에요.',
      areaName: '성수동',
      conditions: const ['술집'],
      places: [AiPlacePick(place: _place('20', '성수 술집', category: '음식점 > 술집'), info: null, reason: '')],
      wantsCourse: false,
    );
  }
}
