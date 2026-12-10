import 'package:course_app/models/models.dart';
import 'package:course_app/screens/ai_place_screen.dart';
import 'package:course_app/services/ai_place_search_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

KakaoPlace place(String id, String name, String category, int distance) => KakaoPlace(
      id: id,
      name: name,
      categoryName: '음식점 > $category',
      addressName: '부산 동구 초량동',
      roadAddressName: '',
      phone: '',
      placeUrl: 'https://place.map.kakao.com/$id',
      x: 129.04,
      y: 35.11,
      distance: distance,
      categoryGroupCode: 'FD6',
    );

/// 받은 말을 기록하고 정해진 답을 주는 가짜 검색
class FakeSearch extends AiPlaceSearchService {
  final calls = <(String, List<String>)>[];
  String? failWith;

  @override
  Future<AiPlaceAnswer> ask(
    String request, {
    List<String> earlier = const [],
    SelectedLocation? here,
    required bool Function(KakaoPlace place) keep,
    Set<String> exclude = const {},
  }) async {
    calls.add((request, earlier));
    if (failWith != null) throw AiPlaceException(failWith!);
    return AiPlaceAnswer(
      reply: '부산역 근처 해산물집이에요.',
      areaName: '부산역',
      conditions: const ['해산물'],
      places: [
        AiPlacePick(place: place('1', '초량 바다횟집', '회', 420), info: null, reason: '회와 조개구이를 같이'),
        AiPlacePick(place: place('2', '부산역 조개구이', '조개구이', 1300), info: null, reason: ''),
      ],
      wantsCourse: request.contains('코스'),
    );
  }
}

void main() {
  Future<(FakeSearch, List<String>)> open(WidgetTester tester, String request) async {
    final fake = FakeSearch();
    final started = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: AiPlaceScreen(
        request: request,
        here: null,
        keep: (_) => true,
        onStartCourse: (p) => started.add(p.name),
        onShowPlace: (_) {},
        onOpenMap: (_) {},
        service: fake,
      ),
    ));
    await tester.pumpAndSettle();
    return (fake, started);
  }

  testWidgets('물어본 말, AI 답, 조건, 장소 카드가 나오고 거리는 기준 동네에서', (tester) async {
    // 다 보이도록 화면을 길게 (아래로 스크롤되면 위 말풍선이 안 그려진다)
    tester.view.physicalSize = const Size(411 * 3, 1400 * 3);
    addTearDown(tester.view.reset);
    await open(tester, '부산역 해산물 맛집 찾아줘');
    expect(find.text('부산역 해산물 맛집 찾아줘'), findsOneWidget);
    expect(find.text('부산역 근처 해산물집이에요.'), findsOneWidget);
    expect(find.text('해산물'), findsOneWidget);
    expect(find.text('초량 바다횟집'), findsOneWidget);
    expect(find.text('부산역에서 420m'), findsOneWidget);
    expect(find.text('부산역에서 1.3km'), findsOneWidget);
    expect(find.text('회와 조개구이를 같이'), findsOneWidget);
  });

  testWidgets('이 장소로 코스 짜기는 그 장소로 코스 흐름을 연다', (tester) async {
    final (_, started) = await open(tester, '부산역 해산물');
    await tester.tap(find.text('이 장소로 코스 짜기').first);
    expect(started, ['초량 바다횟집']);
  });

  testWidgets('코스를 원하면 장소에서 코스로 이어진다고 알려 준다', (tester) async {
    await open(tester, '부산역에서 해산물 맛집 가는 코스 짜줘');
    expect(find.textContaining('이 장소로 코스 짜기\'로 이어서'), findsOneWidget);
  });

  testWidgets('이어서 물으면 앞의 말을 같이 넘긴다', (tester) async {
    final (fake, _) = await open(tester, '부산역 해산물');
    await tester.enterText(find.byType(TextField), '더 싼 데는?');
    await tester.tap(find.byTooltip('보내기'));
    await tester.pumpAndSettle();
    expect(fake.calls.last.$1, '더 싼 데는?');
    expect(fake.calls.last.$2, ['부산역 해산물']);
  });

  testWidgets('못 찾으면 이유를 그대로 보여 준다', (tester) async {
    final fake = FakeSearch()..failWith = '어느 동네에서 찾을지 같이 말해 주세요.';
    await tester.pumpWidget(MaterialApp(
      home: AiPlaceScreen(
        request: '조용한 카페',
        here: null,
        keep: (_) => true,
        onStartCourse: (_) {},
        onShowPlace: (_) {},
        onOpenMap: (_) {},
        service: fake,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('어느 동네에서 찾을지 같이 말해 주세요.'), findsOneWidget);
  });
}
