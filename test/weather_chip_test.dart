import 'package:course_app/models/group.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/models/weather.dart';
import 'package:course_app/services/weather_service.dart';
import 'package:course_app/widgets/meeting_info_card.dart';
import 'package:course_app/widgets/weather_chip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-07 약속 시간 날씨 한 줄 (docs/specs/weather.md)
CourseWeather _rainy(DateTime from, DateTime to) => CourseWeather(
      from: from,
      to: to,
      hours: [
        HourWeather(time: DateTime(from.year, from.month, from.day, from.hour), temp: 4, feelsLike: 1, rainChance: 80, code: 63, precip: 2, pm10: 40),
        HourWeather(time: DateTime(from.year, from.month, from.day, from.hour + 1), temp: 6, feelsLike: 3, rainChance: 60, code: 61, pm10: 95),
      ],
    );

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child)));

void main() {
  tearDown(() => WeatherService.fake = null);

  testWidgets('비 오는 날: 한 줄에 비·기온·미세먼지·챙길 것, 누르면 시간별 예보와 출처', (tester) async {
    final from = DateTime(2026, 12, 8, 14);
    await tester.pumpWidget(_wrap(WeatherChip(weather: _rainy(from, from.add(const Duration(hours: 2))))));
    expect(find.text('비 80% · 4~6°'), findsOneWidget);
    expect(find.text('미세먼지 나쁨'), findsOneWidget);
    expect(find.text('우산 챙기기'), findsOneWidget);

    await tester.tap(find.byType(WeatherChip));
    await tester.pumpAndSettle();
    expect(find.text('약속 시간 날씨'), findsOneWidget);
    expect(find.text('12월 8일 (화) 14:00 ~ 16:00'), findsOneWidget);
    expect(find.text('장소 사이는 걸어가니 우산을 챙기세요'), findsOneWidget);
    expect(find.text('14시'), findsOneWidget);
    expect(find.text('15시'), findsOneWidget);
    expect(find.text('4° (1°)'), findsOneWidget);
    expect(find.text('비 80%'), findsOneWidget);
    expect(find.textContaining('Open-Meteo (CC BY 4.0)'), findsOneWidget);
  });

  testWidgets('날씨를 받으면 보이고, 못 받으면(먼 약속·연결 문제) 아무것도 없다', (tester) async {
    final from = DateTime(2026, 12, 8, 14);
    final window = (from, from.add(const Duration(hours: 2)));
    WeatherService.fake = (lat, lng, f, t) => _rainy(f, t);
    await tester.pumpWidget(_wrap(WeatherForWindow(lat: 37.5, lng: 127.0, window: window)));
    await tester.pump();
    expect(find.byType(WeatherChip), findsOneWidget);

    WeatherService.fake = (lat, lng, f, t) => null;
    await tester.pumpWidget(_wrap(WeatherForWindow(lat: 37.6, lng: 127.0, window: window)));
    await tester.pump();
    expect(find.byType(WeatherChip), findsNothing);

    // 장소를 모르면 묻지도 않는다
    var asked = 0;
    WeatherService.fake = (lat, lng, f, t) {
      asked++;
      return _rainy(f, t);
    };
    await tester.pumpWidget(_wrap(WeatherForWindow(lat: null, lng: 127.0, window: window)));
    await tester.pump();
    expect(find.byType(WeatherChip), findsNothing);
    expect(asked, 0);
  });

  testWidgets('위치·시간이 바뀌면 다시 받는다', (tester) async {
    final asked = <DateTime>[];
    WeatherService.fake = (lat, lng, f, t) {
      asked.add(f);
      return _rainy(f, t);
    };
    final a = DateTime(2026, 12, 8, 14);
    final b = DateTime(2026, 12, 9, 18);
    await tester.pumpWidget(_wrap(WeatherForWindow(lat: 37.5, lng: 127.0, window: (a, a.add(const Duration(hours: 2))))));
    await tester.pump();
    await tester.pumpWidget(_wrap(WeatherForWindow(lat: 37.5, lng: 127.0, window: (a, a.add(const Duration(hours: 2))))));
    await tester.pump();
    expect(asked, [a]);
    await tester.pumpWidget(_wrap(WeatherForWindow(lat: 37.5, lng: 127.0, window: (b, b.add(const Duration(hours: 3))))));
    await tester.pump();
    expect(asked, [a, b]);
  });

  testWidgets('모임 약속 카드: 만나는 곳·약속 시간 날씨, 취소된 모임은 안 보인다', (tester) async {
    final windows = <(DateTime, DateTime)>[];
    WeatherService.fake = (lat, lng, f, t) {
      windows.add((f, t));
      expect((lat, lng), (37.5796, 126.977));
      return _rainy(f, t);
    };
    GroupSession session(GroupStatus status) => GroupSession(
          id: 's',
          hostId: 'h',
          title: '모임',
          status: status,
          situation: null,
          date: DateTime(2026, 12, 8),
          startTime: const TimeOfDay(hour: 14, minute: 0),
          durationHours: 3,
          meetingLocation: const SelectedLocation(displayName: '경복궁역', address: '서울 종로구', x: 126.977, y: 37.5796),
          deadline: null,
          inviteCode: 'ABCDEF',
        );
    await tester.pumpWidget(_wrap(MeetingInfoCard(session: session(GroupStatus.voting))));
    await tester.pump();
    expect(find.byType(WeatherChip), findsOneWidget);
    expect(windows.single, (DateTime(2026, 12, 8, 14), DateTime(2026, 12, 8, 17)));

    await tester.pumpWidget(_wrap(MeetingInfoCard(session: session(GroupStatus.cancelled))));
    await tester.pump();
    expect(find.byType(WeatherChip), findsNothing);
  });

  testWidgets('의견 받기 대기실의 접은 약속 카드 (2026-12-08 C안): 날짜·시간 한 줄 + 장소·구성 + 날씨 알약, [자세히]로 편다', (tester) async {
    WeatherService.fake = (lat, lng, f, t) => _rainy(f, t);
    final session = GroupSession(
      id: 's',
      hostId: 'h',
      title: '모임',
      status: GroupStatus.voting,
      situation: null,
      date: DateTime(2026, 12, 8),
      startTime: const TimeOfDay(hour: 14, minute: 0),
      durationHours: 3,
      meetingLocation: const SelectedLocation(displayName: '경복궁역', address: '서울 종로구', x: 126.977, y: 37.5796),
      deadline: null,
      inviteCode: 'ABCDEF',
    );
    await tester.pumpWidget(_wrap(MeetingInfoCard(session: session, compact: true, onEdit: () {})));
    await tester.pumpAndSettle();
    expect(find.text('12월 8일 (화) 14:00 ~ 17:00'), findsOneWidget);
    expect(find.textContaining('경복궁역 · '), findsOneWidget);
    expect(find.text('약속 정보'), findsNothing);
    expect(find.text('수정'), findsNothing);
    expect(find.text('비 80% · 4~6° · 우산 챙기기'), findsOneWidget);
    expect(find.byType(WeatherChip), findsNothing);

    await tester.tap(find.text('자세히'));
    await tester.pumpAndSettle();
    expect(find.text('약속 정보'), findsOneWidget);
    expect(find.text('수정'), findsOneWidget);
    expect(find.byType(WeatherChip), findsOneWidget);
    expect(find.byType(WeatherPill), findsNothing);

    await tester.tap(find.text('접기'));
    await tester.pumpAndSettle();
    expect(find.text('약속 정보'), findsNothing);

    // 알약을 누르면 한 줄 날씨처럼 시간별 예보
    await tester.tap(find.byType(WeatherPill));
    await tester.pumpAndSettle();
    expect(find.text('약속 시간 날씨'), findsOneWidget);
  });
}
