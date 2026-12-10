import 'dart:async';

import 'package:course_app/models/models.dart';
import 'package:course_app/screens/place_search_screen.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

KakaoPlace place(String name, int distance) => KakaoPlace(
      id: name,
      name: name,
      categoryName: '음식점 > 한식 > 육류,고기 > 갈비',
      addressName: '서울 성동구 성수동2가 1',
      roadAddressName: '',
      phone: '',
      placeUrl: '',
      x: 127.05,
      y: 37.54,
      distance: distance,
      categoryGroupCode: 'FD6',
    );

GooglePlace info(double rating, (int, int)? hours) => GooglePlace(
      id: 'g',
      name: '',
      address: '',
      lat: 0,
      lng: 0,
      rating: rating,
      userRatingCount: 120,
      primaryType: '',
      googleMapsUri: '',
      photoNames: const [],
      // 토요일(6)
      openPeriods: hours == null ? null : [(6, hours.$1 * 60, 6, hours.$2 * 60)],
    );

void main() {
  const here = SelectedLocation(displayName: '성수동2가', address: '', x: 127.05, y: 37.54);
  final infos = {
    '숯불갈비': info(4.4, (11, 22)),
    '한우갈비': info(4.6, (11, 15)), // 토 18시엔 닫음
    '갈비정식': info(3.8, (11, 22)),
  };

  Future<List<String>> shownNames(WidgetTester tester) async => [
        for (final n in infos.keys)
          if (find.text(n).evaluate().isNotEmpty) n,
      ];

  Future<void> open(WidgetTester tester, {List<KakaoPlace>? results}) async {
    tester.view.physicalSize = const Size(411 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: PlaceSearchScreen(
        query: '갈비',
        here: here,
        keep: (_) => true,
        onStartCourse: (_) {},
        onShowPlace: (_) {},
        onOpenMap: (_) {},
        search: (q, h) async => results ?? [place('숯불갈비', 300), place('한우갈비', 500), place('갈비정식', 2500)],
        lookup: (p) async => infos[p.name],
        recentPosts: (p) async => p.name == '숯불갈비' ? 25 : 2,
        clock: () => DateTime(2026, 11, 14, 18),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('평점·영업 상태·요즘 뜨는이 붙고, 칩으로 거른다', (tester) async {
    await open(tester);
    expect(await shownNames(tester), ['숯불갈비', '한우갈비', '갈비정식']);
    expect(find.text('요즘 뜨는'), findsOneWidget);
    expect(find.text('영업 종료'), findsOneWidget);
    expect(find.text('성수동2가 주변 3곳'), findsOneWidget);

    await tester.tap(find.text('영업 중').first);
    await tester.pumpAndSettle();
    expect(await shownNames(tester), ['숯불갈비', '갈비정식']);

    await tester.tap(find.text('평점 4.0+'));
    await tester.pumpAndSettle();
    expect(await shownNames(tester), ['숯불갈비']);
    expect(find.text('성수동2가 주변 · 영업 중 · 평점 4.0+ 1곳'), findsOneWidget);
  });

  testWidgets('0곳이면 AI에게 조건 말하기와 필터 초기화', (tester) async {
    // 모두 걸어서 10분 넘는 곳
    await open(tester, results: [place('숯불갈비', 1200), place('한우갈비', 1500), place('갈비정식', 2500)]);
    // 칩 줄 끝이라 화면 밖일 수 있다
    await tester.ensureVisible(find.text('걸어서 10분'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('걸어서 10분'));
    await tester.pumpAndSettle();
    expect(await shownNames(tester), isEmpty);
    expect(find.text('조건에 맞는 곳이 없어요'), findsOneWidget);

    await tester.tap(find.text('필터 초기화'));
    await tester.pumpAndSettle();
    expect(await shownNames(tester), hasLength(3));
  });

  testWidgets('AI에게 조건 더 말하기는 검색어·동네·필터를 이어서 넘긴다', (tester) async {
    await open(tester);
    await tester.tap(find.text('영업 중').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI에게 조건 더 말하기'));
    await tester.pumpAndSettle();
    expect(find.text('AI 장소 찾기'), findsOneWidget);
    expect(find.textContaining('"갈비"에서 뭘 더 원해요?'), findsOneWidget);
    expect(find.text('주차 되는 곳'), findsOneWidget);
  });

  testWidgets('Google 조회는 화면에 보이는 곳만, 평점 필터를 켜면 전부', (tester) async {
    tester.view.physicalSize = const Size(411 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final asked = <String>{};
    await tester.pumpWidget(MaterialApp(
      home: PlaceSearchScreen(
        query: '갈비',
        here: here,
        keep: (_) => true,
        onStartCourse: (_) {},
        onShowPlace: (_) {},
        onOpenMap: (_) {},
        search: (q, h) async => [for (var i = 0; i < 30; i++) place('갈비집$i', 100 + i * 10)],
        lookup: (p) async {
          asked.add(p.name);
          return info(4.5, (11, 22));
        },
        recentPosts: (p) async => 0,
        clock: () => DateTime(2026, 11, 14, 18),
      ),
    ));
    await tester.pumpAndSettle();
    expect(asked, isNotEmpty);
    expect(asked.length, lessThan(30));
    expect(asked, contains('갈비집0'));

    await tester.tap(find.text('평점 4.0+'));
    await tester.pumpAndSettle();
    expect(asked, hasLength(30));
  });

  testWidgets('필터 시트: 열어 둔 사이 평점 조회가 끝나면 남는 개수가 바뀐다 (2026-11-24 버그 점검 L6)', (tester) async {
    tester.view.physicalSize = const Size(411 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // 평점 조회를 붙잡아 두었다가 시트를 연 뒤에 끝낸다
    final pending = <String, Completer<GooglePlace?>>{};
    await tester.pumpWidget(MaterialApp(
      home: PlaceSearchScreen(
        query: '갈비',
        here: here,
        keep: (_) => true,
        onStartCourse: (_) {},
        onShowPlace: (_) {},
        onOpenMap: (_) {},
        search: (q, h) async => [place('숯불갈비', 300), place('한우갈비', 500), place('갈비정식', 2500)],
        lookup: (p) => pending.putIfAbsent(p.name, () => Completer<GooglePlace?>()).future,
        recentPosts: (p) async => 0,
        clock: () => DateTime(2026, 11, 14, 18),
      ),
    ));
    // '평점 확인 중' 표시가 계속 돌아서 pumpAndSettle 대신 시간을 정해 넘긴다
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byTooltip('필터'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.text('4.5+'));
    await tester.pump();
    expect(find.text('결과 보기 0곳'), findsOneWidget); // 아직 평점을 모른다

    for (final entry in pending.entries) {
      entry.value.complete(infos[entry.key]);
    }
    await tester.pump();
    expect(find.text('결과 보기 1곳'), findsOneWidget); // 한우갈비 4.6
  });

  testWidgets('필터 시트: 고르면 남는 개수가 바로 보이고 적용된다', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('필터'));
    await tester.pumpAndSettle();
    expect(find.text('결과 보기 3곳'), findsOneWidget);
    await tester.tap(find.text('지금 영업 중'));
    await tester.pumpAndSettle();
    expect(find.text('결과 보기 2곳'), findsOneWidget);
    await tester.tap(find.text('평점 높은'));
    await tester.tap(find.text('결과 보기 2곳'));
    await tester.pumpAndSettle();
    expect(find.text('평점 높은 순'), findsOneWidget);
    expect(await shownNames(tester), ['숯불갈비', '갈비정식']);
  });
}
