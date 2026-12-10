import 'package:course_app/models/models.dart';
import 'package:course_app/screens/api_course_recommend_screen.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/weather_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-10 아이폰 웹: 결과 화면에서 왼쪽 끝을 밀면(사파리 뒤로 가기) 묻지 않고 설문으로 돌아가 코스가 사라졌다.
/// 아직 등록하지 않은 코스면 뒤로 가기 전에 묻는다.
void main() {
  RecommendedCourse course() => RecommendedCourse(
        headerTitle: '강남 저녁 코스',
        stops: const [
          CourseStop(
            category: '식사',
            timeRange: '18:00 ~ 19:00',
            name: '따뜻한 국밥집',
            info: '음식점 > 한식 · 서울 강남구',
            icon: Icons.place,
            color: Colors.orange,
          ),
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
      );

  CourseFlowData data() {
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    return CourseFlowData(mode: FlowMode.solo)
      ..date = DateTime(tomorrow.year, tomorrow.month, tomorrow.day)
      ..startTime = const TimeOfDay(hour: 18, minute: 0)
      ..durationHours = 3
      ..meetingLocation = const SelectedLocation(displayName: '강남역', address: '서울 강남구', x: 127.0276, y: 37.4979);
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 1700 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) =>
                    ApiCourseRecommendScreen(data: data(), isAlternate: false, preloaded: Future.value(course())),
              )),
              child: const Text('설문 화면'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('설문 화면'));
    await tester.pumpAndSettle();
  }

  setUp(() => WeatherService.fake = (lat, lng, f, t) => null);
  tearDown(() => WeatherService.fake = null);

  testWidgets('뒤로 가기(스와이프·뒤로 키)를 하면 바로 닫지 않고 묻는다', (tester) async {
    await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('이 코스를 저장하지 않고 나갈까요?'), findsOneWidget);
    expect(find.text('따뜻한 국밥집'), findsWidgets);
  });

  testWidgets('계속 보기를 누르면 코스 화면이 그대로 남는다', (tester) async {
    await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('계속 보기'));
    await tester.pumpAndSettle();
    expect(find.text('따뜻한 국밥집'), findsWidgets);
    expect(find.text('설문 화면'), findsNothing);
  });

  testWidgets('나가기를 누르면 앞 화면으로 돌아간다', (tester) async {
    await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('나가기'));
    await tester.pumpAndSettle();
    expect(find.text('설문 화면'), findsOneWidget);
  });
}
