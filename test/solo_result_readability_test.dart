import 'package:course_app/models/models.dart';
import 'package:course_app/models/weather.dart';
import 'package:course_app/screens/api_course_recommend_screen.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/weather_service.dart';
import 'package:course_app/widgets/course_reasons.dart';
import 'package:course_app/widgets/weather_chip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-09 상황별 추천 결과 화면 가독성: 12/8 모임 대기실 C안(요약 먼저 + 'AI가 이렇게 짠 이유' 띠 + 주의는 카드 배지)을
/// 상황별에도. 코스 위 주황 안내 상자·아쉬웠던 곳 상자·식사 위 알레르기 줄을 띠와 창으로 모으고, 날씨는 요약 상자 안 알약으로.
void main() {
  const weatherLine = '비 예보(80%)가 있어서 활동은 실내로 골랐어요. 장소 사이는 걸어가니 우산을 챙기세요';
  const swapLine = '근처에서 고른 활동(방탈출)을 찾지 못해서 다른 활동으로 골랐어요';
  const summary = '비 오는 저녁, 따뜻한 국밥 뒤 실내에서 쉬어 가는 코스예요';

  CourseStop stop(String category, String name, {String reason = ''}) => CourseStop(
        category: category,
        timeRange: '18:00 ~ 19:00',
        name: name,
        info: '음식점 > $category · 서울 강남구',
        icon: Icons.place,
        color: Colors.orange,
        reason: reason,
      );

  RecommendedCourse course({
    String notice = '$weatherLine\n$swapLine',
    String summaryText = summary,
    bool ai = true,
    List<String> skipped = const ['모퉁이 디저트'],
    bool placeReason = true,
  }) =>
      RecommendedCourse(
        headerTitle: '비 오는 날 강남 데이트',
        stops: [
          stop('식사', '따뜻한 국밥집', reason: placeReason ? '비 오는 날 따뜻한 국물로 시작해요' : ''),
          stop('디저트', '작은 케이크집'),
          stop('활동', '실내 보드게임카페'),
        ],
        estimatedDuration: '3시간',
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
        summary: summaryText,
        aiGenerated: ai,
        notice: notice,
        skippedPlaces: skipped,
      );

  CourseFlowData data({bool dietary = true}) {
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final d = CourseFlowData(mode: FlowMode.solo)
      ..date = DateTime(tomorrow.year, tomorrow.month, tomorrow.day)
      ..startTime = const TimeOfDay(hour: 18, minute: 0)
      ..durationHours = 3
      ..meetingLocation = const SelectedLocation(displayName: '강남역', address: '서울 강남구', x: 127.0276, y: 37.4979);
    d.withWhom.add('연인');
    if (dietary) d.dietaryRestrictions.add('견과류');
    return d;
  }

  CourseWeather rain(DateTime from, DateTime to) => CourseWeather(
        from: from,
        to: to,
        hours: [
          HourWeather(time: from, temp: 7, feelsLike: 4, rainChance: 80, code: 63, precip: 2, pm10: 30),
          HourWeather(time: from.add(const Duration(hours: 1)), temp: 6, feelsLike: 3, rainChance: 70, code: 61, pm10: 30),
        ],
      );

  Future<void> open(WidgetTester tester, RecommendedCourse c, {bool dietary = true}) async {
    tester.view.physicalSize = const Size(390 * 2, 1700 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: ApiCourseRecommendScreen(data: data(dietary: dietary), isAlternate: false, preloaded: Future.value(c)),
    ));
    await tester.pumpAndSettle();
  }

  setUp(() => WeatherService.fake = (lat, lng, f, t) => rain(f, t));
  tearDown(() => WeatherService.fake = null);

  testWidgets('안내는 코스 이름 아래 띠 하나로 모이고, 주의는 카드 배지로 (코스 위 안내 상자·알레르기 줄은 없다)', (tester) async {
    await open(tester, course());

    // 띠: 제목 + 코스를 바꾼 이유 두 개
    expect(find.text('AI가 이렇게 짠 이유'), findsOneWidget);
    expect(find.text('비 예보라 실내로 · 대신 넣은 활동'), findsOneWidget);
    // 띠는 코스 이름 아래, 첫 장소 위
    final bannerY = tester.getTopLeft(find.byType(CourseReasonBanner)).dy;
    expect(bannerY, greaterThan(tester.getTopLeft(find.text('비 오는 날 강남 데이트')).dy));
    expect(bannerY, lessThan(tester.getTopLeft(find.text('따뜻한 국밥집')).dy));

    // 예전처럼 화면에 바로 펼쳐진 안내 문장은 없다
    expect(find.textContaining('비 예보(80%)가 있어서'), findsNothing);
    expect(find.text(swapLine), findsNothing);
    expect(find.textContaining('지난번 아쉬웠던'), findsNothing);
    expect(find.text('관리'), findsNothing);
    expect(find.text('알레르기 성분은 메뉴에서 직접 확인해 주세요'), findsNothing);

    // 카드 배지: 먹는 곳(식사·디저트 가게)마다 알레르기 확인, 대신 넣은 활동에는 회색 배지
    expect(find.text('알레르기 확인'), findsNWidgets(2));
    expect(find.text('대신 넣은 곳'), findsOneWidget);
    // 장소마다 AI가 고른 이유는 카드에 그대로
    expect(find.text('비 오는 날 따뜻한 국물로 시작해요'), findsOneWidget);

    // 날씨는 큰 카드 대신 요약 상자 안 알약
    expect(find.byType(WeatherPill), findsOneWidget);
    expect(find.byType(WeatherChip), findsNothing);
    expect(find.textContaining('우산 챙기기'), findsOneWidget);
  });

  testWidgets('띠를 누르면 AI 한 줄 소개 → 이유(원래 문장) → 가기 전에 확인해 주세요, 아쉬웠던 곳 줄에는 [관리]', (tester) async {
    await open(tester, course());
    await tester.tap(find.byType(CourseReasonBanner));
    await tester.pumpAndSettle();

    final sheet = find.byType(CourseReasonsSheet);
    expect(sheet, findsOneWidget);
    Finder inSheet(String text) => find.descendant(of: sheet, matching: find.text(text));
    expect(inSheet(summary), findsOneWidget);
    expect(inSheet('비 예보라 실내로'), findsOneWidget);
    expect(inSheet(weatherLine), findsOneWidget);
    expect(inSheet('고른 활동 대신 넣은 곳'), findsOneWidget);
    expect(inSheet(swapLine), findsOneWidget);
    expect(inSheet('지난번 아쉬웠던 곳 뺌'), findsOneWidget);
    expect(inSheet('지난번 아쉬웠던 모퉁이 디저트는 빼고 골랐어요'), findsOneWidget);
    expect(inSheet('관리'), findsOneWidget);
    expect(inSheet('가기 전에 확인해 주세요'), findsOneWidget);
    expect(inSheet('알레르기 성분은 메뉴에서 직접 확인해 주세요'), findsOneWidget);
    // 주의는 이유 아래
    expect(
      tester.getTopLeft(inSheet('알레르기 확인')).dy,
      greaterThan(tester.getTopLeft(inSheet('지난번 아쉬웠던 곳 뺌')).dy),
    );
  });

  testWidgets('편집 중에는 띠를 숨기고, 완료하면 다시 보인다', (tester) async {
    await open(tester, course());
    await tester.tap(find.text('편집'));
    await tester.pumpAndSettle();
    expect(find.byType(CourseReasonBanner), findsNothing);
    expect(find.text('알레르기 확인'), findsNWidgets(2));

    await tester.tap(find.text('완료'));
    await tester.pumpAndSettle();
    expect(find.byType(CourseReasonBanner), findsOneWidget);
  });

  testWidgets('AI가 짜지 않은 코스는 "코스를 이렇게 짠 이유"', (tester) async {
    await open(
      tester,
      course(notice: CourseApiService.missingSlotsNotice(['카페'], 15), summaryText: '', ai: false, skipped: const []),
    );
    expect(find.text('코스를 이렇게 짠 이유'), findsOneWidget);
    expect(find.text('AI가 이렇게 짠 이유'), findsNothing);
    expect(find.text('카페는 빼고'), findsOneWidget);
  });

  testWidgets('이유는 없고 AI 한 줄 소개만 있으면 띠 아랫줄이 그 소개', (tester) async {
    await open(tester, course(notice: '', skipped: const []), dietary: false);
    expect(find.text('AI가 이렇게 짠 이유'), findsOneWidget);
    expect(find.text(summary), findsOneWidget);
  });

  // 2026-12-10 사용자 지적: 바꾼 일이 없는 코스는 이유 창에 알레르기 주의만 있었다 → 장소마다 고른 이유를 넣는다
  testWidgets('바꾼 일이 없어도 장소를 고른 이유가 있으면 이유 띠와 창에 나온다', (tester) async {
    await open(tester, course(notice: '', summaryText: '', skipped: const []));
    expect(find.text('AI가 이렇게 짠 이유'), findsOneWidget);
    expect(find.text('가기 전에 확인해 주세요'), findsNothing);
    await tester.tap(find.byType(CourseReasonBanner));
    await tester.pumpAndSettle();
    final sheet = find.byType(CourseReasonsSheet);
    expect(find.descendant(of: sheet, matching: find.text('식사 · 따뜻한 국밥집')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('비 오는 날 따뜻한 국물로 시작해요')), findsWidgets);
    expect(find.descendant(of: sheet, matching: find.text('알레르기 성분은 메뉴에서 직접 확인해 주세요')), findsOneWidget);
  });

  testWidgets('주의만 있으면 "가기 전에 확인해 주세요" 띠, 아무것도 없으면 띠가 없다', (tester) async {
    await open(tester, course(notice: '', summaryText: '', ai: false, skipped: const [], placeReason: false));
    expect(find.text('가기 전에 확인해 주세요'), findsOneWidget);
    expect(find.text('AI가 이렇게 짠 이유'), findsNothing);
    await tester.tap(find.byType(CourseReasonBanner));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(CourseReasonsSheet), matching: find.text('알레르기 성분은 메뉴에서 직접 확인해 주세요')),
      findsOneWidget,
    );
    // 창 제목이 이미 '가기 전에 확인해 주세요'라서 같은 말을 한 번 더 쓰지 않는다
    expect(
      find.descendant(of: find.byType(CourseReasonsSheet), matching: find.text('가기 전에 확인해 주세요')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    await open(tester, course(notice: '', summaryText: '', ai: false, skipped: const [], placeReason: false),
        dietary: false);
    expect(find.byType(CourseReasonBanner), findsNothing);
  });
}
