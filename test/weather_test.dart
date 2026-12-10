import 'dart:convert';

import 'package:course_app/models/models.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/models/weather.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/weather_service.dart';
import 'package:course_app/utils/kst.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 2026-12-07 날씨 (docs/specs/weather.md): 예보 모델·Open-Meteo 받기·엔진 도우미

HourWeather _hour(int h, {double? temp, double? feels, int? pop, double? mm, int? code, double? pm10, double? pm25}) =>
    HourWeather(
      time: DateTime(2026, 12, 7, h),
      temp: temp,
      feelsLike: feels,
      rainChance: pop,
      precip: mm,
      code: code,
      pm10: pm10,
      pm25: pm25,
    );

CourseWeather _weather(List<HourWeather> hours) =>
    CourseWeather(from: hours.first.time, to: hours.last.time.add(const Duration(hours: 1)), hours: hours);

KakaoPlace _place(String name, String category) => KakaoPlace(
      id: name,
      name: name,
      categoryName: category,
      addressName: '',
      roadAddressName: '',
      phone: '',
      placeUrl: '',
      x: 126.9,
      y: 37.5,
      distance: 0,
    );

/// Open-Meteo 예보 답 흉내 (시간마다 같은 값, [day]부터 [days]일)
Map<String, dynamic> _forecastJson(DateTime day, {int pop = 0, int code = 1, double temp = 5, int days = 1}) {
  final times = [
    for (var d = 0; d < days; d++)
      for (var h = 0; h < 24; h++) '${_d(day.add(Duration(days: d)))}T${h.toString().padLeft(2, '0')}:00',
  ];
  return {
    'hourly': {
      'time': times,
      'temperature_2m': [for (var i = 0; i < times.length; i++) temp + (i % 24) / 10],
      'apparent_temperature': [for (var i = 0; i < times.length; i++) temp - 3],
      'precipitation_probability': [for (var i = 0; i < times.length; i++) pop],
      'precipitation': [for (var i = 0; i < times.length; i++) pop >= 60 ? 1.2 : 0.0],
      'weather_code': [for (var i = 0; i < times.length; i++) code],
    },
  };
}

Map<String, dynamic> _airJson(DateTime day, {double pm10 = 20, double? pm25 = 10}) => {
      'hourly': {
        'time': [for (var h = 0; h < 24; h++) '${_d(day)}T${h.toString().padLeft(2, '0')}:00'],
        'pm10': [for (var h = 0; h < 24; h++) pm10],
        'pm2_5': [for (var h = 0; h < 24; h++) pm25],
      },
    };

String _d(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

void main() {
  group('하늘·미세먼지 등급', () {
    test('WMO 코드 → 하늘', () {
      expect(Sky.ofCode(0), Sky.clear);
      expect(Sky.ofCode(1), Sky.clear);
      expect(Sky.ofCode(2), Sky.partly);
      expect(Sky.ofCode(3), Sky.cloudy);
      expect(Sky.ofCode(45), Sky.fog);
      expect(Sky.ofCode(53), Sky.drizzle);
      expect(Sky.ofCode(63), Sky.rain);
      expect(Sky.ofCode(81), Sky.rain);
      expect(Sky.ofCode(73), Sky.snow);
      expect(Sky.ofCode(86), Sky.snow);
      expect(Sky.ofCode(95), Sky.thunder);
      expect(Sky.ofCode(null), isNull);
      expect(Sky.ofCode(42), isNull);
      expect(Sky.rain.wet, isTrue);
      expect(Sky.cloudy.wet, isFalse);
    });

    test('미세먼지 등급은 환경부 기준, 둘 중 나쁜 쪽', () {
      expect(AirGrade.ofPm10(30), AirGrade.good);
      expect(AirGrade.ofPm10(31), AirGrade.normal);
      expect(AirGrade.ofPm10(80), AirGrade.normal);
      expect(AirGrade.ofPm10(81), AirGrade.bad);
      expect(AirGrade.ofPm10(151), AirGrade.veryBad);
      expect(AirGrade.ofPm25(15), AirGrade.good);
      expect(AirGrade.ofPm25(36), AirGrade.bad);
      expect(AirGrade.ofPm25(76), AirGrade.veryBad);
      expect(AirGrade.ofPm10(-1), isNull);
      expect(AirGrade.worst(AirGrade.good, AirGrade.bad), AirGrade.bad);
      expect(AirGrade.worst(null, AirGrade.normal), AirGrade.normal);
      expect(_hour(18, pm10: 40, pm25: 40).air, AirGrade.bad);
    });
  });

  group('비·눈 판단', () {
    test('강수 확률 60% 이상이면 비, 40~59%는 비 코드나 0.5mm 이상일 때만', () {
      expect(_hour(18, pop: 60).wet, isTrue);
      expect(_hour(18, pop: 45, code: 3).wet, isFalse);
      expect(_hour(18, pop: 45, code: 61).wet, isTrue);
      expect(_hour(18, pop: 45, mm: 0.6).wet, isTrue);
      expect(_hour(18, pop: 30, code: 61, mm: 1).wet, isFalse); // 확률이 낮으면 약한 비 예보로 빼지 않는다
      // 확률을 모르면 코드·강수량으로
      expect(_hour(18, code: 61).wet, isTrue);
      expect(_hour(18, code: 3).wet, isFalse);
    });

    test('눈: 눈 코드이거나 0° 이하인데 내리면', () {
      expect(_hour(18, pop: 80, code: 73, temp: 1).snowy, isTrue);
      expect(_hour(18, pop: 80, code: 61, temp: -1).snowy, isTrue);
      expect(_hour(18, pop: 80, code: 61, temp: 3).snowy, isFalse);
    });
  });

  group('코스 시간 날씨', () {
    test('맑은 날: 걱정 없음, 한 줄은 하늘·기온', () {
      final w = _weather([_hour(18, temp: 3.4, pop: 0, code: 1), _hour(19, temp: 5.6, pop: 10, code: 2)]);
      expect(w.concern, isNull);
      expect(w.avoidOutdoor, isFalse);
      expect(w.headline, '구름 조금 · 3~6°');
      expect(w.notice(), isNull);
      expect(w.airLabel, isNull);
    });

    test('비가 오는 시간이 있으면 비 (가장 높은 확률을 보여 준다)', () {
      final w = _weather([
        _hour(18, temp: 5, pop: 20, code: 3),
        _hour(19, temp: 4, pop: 70, code: 63),
        _hour(20, temp: 4, pop: 90, code: 61),
      ]);
      expect(w.concern, WeatherConcern.rain);
      expect(w.avoidOutdoor, isTrue);
      expect(w.sky, Sky.rain);
      expect(w.headline, '비 90% · 4~5°');
      expect(w.tip, '장소 사이는 걸어가니 우산을 챙기세요');
      expect(w.notice(), '약속 시간에 비 예보(90%)가 있어요. 장소 사이는 걸어가니 우산을 챙기세요');
      expect(w.notice(droppedOutdoor: true), '비 예보(90%)가 있어서 활동은 실내로 골랐어요. 장소 사이는 걸어가니 우산을 챙기세요');
      expect(
        w.notice(keptOutdoor: '경복궁'),
        '비 예보(90%)가 있어서 실내 활동을 찾았는데 근처에 없어 경복궁을 넣었어요. 장소 사이는 걸어가니 우산을 챙기세요',
      );
      expect(
        w.notice(keptOutdoor: '서울숲'),
        '비 예보(90%)가 있어서 실내 활동을 찾았는데 근처에 없어 서울숲을 넣었어요. 장소 사이는 걸어가니 우산을 챙기세요',
      );
    });

    test('뇌우·눈은 그 하늘로, 확률을 모르면 "비 예보"', () {
      expect(_weather([_hour(18, pop: 80, code: 95)]).sky, Sky.thunder);
      final snow = _weather([_hour(18, pop: 70, code: 73, temp: -2)]);
      expect(snow.concern, WeatherConcern.snow);
      expect(snow.headline, '눈 70% · -2°');
      expect(_weather([_hour(18, code: 63, temp: 5)]).skyLabel, '비 예보');
    });

    test('비 예보가 약하면(40% 미만) 하늘은 흐림까지만 쓰고 걱정하지 않는다', () {
      final w = _weather([_hour(18, pop: 30, code: 61, temp: 6)]);
      expect(w.concern, isNull);
      expect(w.sky, Sky.cloudy);
    });

    test('미세먼지 나쁨 → 활동 실내, 마스크', () {
      final w = _weather([_hour(18, pop: 0, code: 1, temp: 10, pm10: 95, pm25: 30)]);
      expect(w.concern, WeatherConcern.dust);
      expect(w.airLabel, '미세먼지 나쁨');
      expect(w.notice(droppedOutdoor: true), '미세먼지가 나쁠 것 같아서 활동은 실내로 골랐어요. 마스크를 챙기세요');
    });

    test('아주 추운·더운 날 (체감 -10° 이하, 33° 이상)', () {
      final cold = _weather([_hour(18, temp: -6, feels: -12, pop: 0, code: 0)]);
      expect(cold.concern, WeatherConcern.cold);
      expect(cold.notice(), '약속 시간에 체감 -12°로 많이 추울 것 같아요. 따뜻하게 입고 오세요');
      final hot = _weather([_hour(14, temp: 31, feels: 35, pop: 0, code: 0)]);
      expect(hot.concern, WeatherConcern.heat);
      expect(hot.tip, '물을 챙기고 그늘로 다니세요');
      // 체감을 모르면 기온으로
      expect(_weather([_hour(18, temp: -11, pop: 0, code: 0)]).concern, WeatherConcern.cold);
    });

    test('비가 미세먼지보다 먼저', () {
      final w = _weather([_hour(18, pop: 80, code: 61, temp: 5, pm10: 120)]);
      expect(w.concern, WeatherConcern.rain);
      expect(w.airLabel, '미세먼지 나쁨');
    });

    test('을/를', () {
      expect(CourseWeather.objectParticle('경복궁'), '을');
      expect(CourseWeather.objectParticle('서울숲'), '을');
      expect(CourseWeather.objectParticle('망원한강공원'), '을');
      expect(CourseWeather.objectParticle('노들섬 '), '을');
      expect(CourseWeather.objectParticle('청계천'), '을');
      expect(CourseWeather.objectParticle('석촌호수'), '를');
      expect(CourseWeather.objectParticle('N서울타워'), '를');
      expect(CourseWeather.objectParticle('CGV'), '를');
    });
  });

  group('Open-Meteo 답 읽기', () {
    test('예보와 미세먼지를 같은 시각끼리 붙이고, 약속 시간에 걸치는 시간만 남긴다', () {
      final day = DateTime(2026, 12, 7);
      final hours = WeatherService.parse(_forecastJson(day, pop: 70, code: 61), _airJson(day, pm10: 90));
      expect(hours, hasLength(24));
      expect(hours[18].time, DateTime(2026, 12, 7, 18));
      expect(hours[18].rainChance, 70);
      expect(hours[18].pm10, 90);
      // 18:30 ~ 20:30 → 18·19·20시
      final w = WeatherService.cut(hours, DateTime(2026, 12, 7, 18, 30), DateTime(2026, 12, 7, 20, 30))!;
      expect([for (final h in w.hours) h.time.hour], [18, 19, 20]);
      expect(w.concern, WeatherConcern.rain);
      expect(w.air, AirGrade.bad);
      // 겹치는 시간이 없으면 null
      expect(WeatherService.cut(hours, DateTime(2026, 12, 8, 1), DateTime(2026, 12, 8, 2)), isNull);
    });

    test('미세먼지 값이 비어 있거나(null) 답이 없으면 미세먼지만 모른다', () {
      final day = DateTime(2026, 12, 7);
      final hours = WeatherService.parse(_forecastJson(day), _airJson(day, pm10: 20, pm25: null));
      expect(hours[10].pm25, isNull);
      expect(hours[10].air, AirGrade.good);
      expect(WeatherService.parse(_forecastJson(day))[10].air, isNull);
      // 모양이 다르면 빈 목록
      expect(WeatherService.parse({'error': true}), isEmpty);
      expect(WeatherService.parse({'hourly': {'time': 'x'}}), isEmpty);
    });

    test('주소: 한국 시간대, 날짜 범위, 시간별 항목', () {
      final uri = WeatherService.forecastUri(37.55, 126.9, DateTime(2026, 12, 7), DateTime(2026, 12, 8));
      expect(uri.host, 'api.open-meteo.com');
      expect(uri.queryParameters['timezone'], 'Asia/Seoul');
      expect(uri.queryParameters['start_date'], '2026-12-07');
      expect(uri.queryParameters['end_date'], '2026-12-08');
      expect(uri.queryParameters['hourly'], contains('precipitation_probability'));
      final air = WeatherService.airUri(37.55, 126.9, DateTime(2026, 12, 7), DateTime(2026, 12, 7));
      expect(air.host, 'air-quality-api.open-meteo.com');
      expect(air.queryParameters['hourly'], 'pm10,pm2_5');
    });
  });

  group('예보 받기 (가짜 HTTP)', () {
    late List<Uri> asked;
    late bool failForecast;
    late bool failAir;
    setUp(() {
      WeatherService.live = true;
      WeatherService.fake = null;
      WeatherService.instance.clearCache();
      asked = [];
      failForecast = false;
      failAir = false;
    });
    tearDown(() {
      WeatherService.live = false;
      WeatherService.instance.clearCache();
    });

    Future<T> run<T>(Future<T> Function() body) => http.runWithClient(
          body,
          () => MockClient((request) async {
            asked.add(request.url);
            final day = DateTime.parse(request.url.queryParameters['start_date']!);
            final days = DateTime.parse(request.url.queryParameters['end_date']!).difference(day).inDays + 1;
            if (request.url.host == WeatherService.airHost) {
              if (failAir) return http.Response('error', 500);
              return http.Response(jsonEncode(_airJson(day, pm10: 100)), 200);
            }
            if (failForecast) return http.Response('{"error":true}', 400);
            return http.Response(jsonEncode(_forecastJson(day, pop: 80, code: 63, days: days)), 200);
          }),
        );

    DateTime at(int days, int hour) {
      final now = Kst.now();
      return DateTime(now.year, now.month, now.day, hour).add(Duration(days: days));
    }

    test('내일 저녁 약속: 예보·미세먼지를 받아 약속 시간만', () async {
      final from = at(1, 18);
      final w = await run(() => WeatherService.instance.forWindow(lat: 37.55, lng: 126.92, from: from, to: from.add(const Duration(hours: 3))));
      expect(w, isNotNull);
      expect(w!.hours, hasLength(3));
      expect(w.concern, WeatherConcern.rain);
      expect(w.air, AirGrade.bad);
      expect(asked.map((u) => u.host).toSet(), {WeatherService.forecastHost, WeatherService.airHost});
    });

    test('같은 동네·날짜는 다시 묻지 않는다 (가까운 곳도 같은 칸)', () async {
      final from = at(1, 18);
      await run(() => WeatherService.instance.forWindow(lat: 37.55, lng: 126.92, from: from, to: from.add(const Duration(hours: 3))));
      final before = asked.length;
      final again = await run(() => WeatherService.instance.forWindow(lat: 37.551, lng: 126.921, from: from.add(const Duration(hours: 1)), to: from.add(const Duration(hours: 2))));
      expect(asked.length, before);
      expect(again!.hours, hasLength(1));
    });

    test('미세먼지는 5일 안만 묻는다, 예보는 16일 안만', () async {
      final far = at(9, 12);
      final w = await run(() => WeatherService.instance.forWindow(lat: 37.55, lng: 126.92, from: far, to: far.add(const Duration(hours: 2))));
      expect(w, isNotNull);
      expect(w!.air, isNull);
      expect(asked.every((u) => u.host == WeatherService.forecastHost), isTrue);

      asked.clear();
      final tooFar = at(16, 12);
      expect(await run(() => WeatherService.instance.forWindow(lat: 37.55, lng: 126.92, from: tooFar, to: tooFar.add(const Duration(hours: 2)))), isNull);
      expect(asked, isEmpty);
    });

    test('이미 지난 약속은 묻지 않는다', () async {
      final past = at(-1, 12);
      expect(await run(() => WeatherService.instance.forWindow(lat: 37.55, lng: 126.92, from: past, to: past.add(const Duration(hours: 2)))), isNull);
      expect(asked, isEmpty);
    });

    test('예보가 실패하면 null, 미세먼지만 실패하면 예보는 그대로', () async {
      final from = at(1, 18);
      failAir = true;
      final w = await run(() => WeatherService.instance.forWindow(lat: 37.55, lng: 126.92, from: from, to: from.add(const Duration(hours: 2))));
      expect(w, isNotNull);
      expect(w!.air, isNull);

      WeatherService.instance.clearCache();
      failForecast = true;
      expect(await run(() => WeatherService.instance.forWindow(lat: 37.55, lng: 126.92, from: from, to: from.add(const Duration(hours: 2)))), isNull);
    });

    test('자정을 넘는 약속은 이틀치를 한 번에', () async {
      final from = at(1, 22);
      final w = await run(() => WeatherService.instance.forWindow(lat: 37.55, lng: 126.92, from: from, to: from.add(const Duration(hours: 4))));
      final forecast = asked.firstWhere((u) => u.host == WeatherService.forecastHost);
      expect(forecast.queryParameters['end_date'], isNot(forecast.queryParameters['start_date']));
      expect(w!.hours.map((h) => h.time.hour).toList(), [22, 23, 0, 1]);
    });

    test('테스트에서는 꺼져 있다 (live=false면 묻지 않는다)', () async {
      WeatherService.live = false;
      final from = at(1, 18);
      expect(await run(() => WeatherService.instance.forWindow(lat: 37.55, lng: 126.92, from: from, to: from.add(const Duration(hours: 2)))), isNull);
      expect(asked, isEmpty);
    });
  });

  group('코스 흐름과 엔진 도우미', () {
    tearDown(() => WeatherService.fake = null);

    CourseFlowData flow({int hour = 18}) => CourseFlowData(mode: FlowMode.solo)
      ..date = DateTime(2026, 12, 8)
      ..startTime = TimeOfDay(hour: hour, minute: 30)
      ..durationHours = 3
      ..meetingLocation = const SelectedLocation(displayName: '망원역', address: '', x: 126.9105, y: 37.5559);

    test('약속 시간·약속 key', () {
      final data = flow();
      final (from, to) = WeatherService.windowOf(data)!;
      expect(from, DateTime(2026, 12, 8, 18, 30));
      expect(to, DateTime(2026, 12, 8, 21, 30));
      final key = WeatherService.keyOf(data);
      expect(key, isNotNull);
      data.startTime = const TimeOfDay(hour: 12, minute: 0);
      expect(WeatherService.keyOf(data), isNot(key));
      expect(WeatherService.keyOf(CourseFlowData(mode: FlowMode.solo)), isNull);
    });

    test('prepareWeather: 한 번 받고, 약속이 바뀌면 다시 받는다', () async {
      var calls = 0;
      WeatherService.fake = (lat, lng, from, to) {
        calls++;
        return CourseWeather(from: from, to: to, hours: [HourWeather(time: from, rainChance: 80, code: 61, temp: 4)]);
      };
      final data = flow();
      await CourseApiService.prepareWeather(data);
      expect(data.weather?.concern, WeatherConcern.rain);
      expect(CourseApiService.indoorOnly(data), isTrue);
      await CourseApiService.prepareWeather(data);
      expect(calls, 1);
      data.startTime = const TimeOfDay(hour: 12, minute: 0);
      await CourseApiService.prepareWeather(data);
      expect(calls, 2);
      // 날짜를 지우면 날씨도 지운다
      data.date = null;
      await CourseApiService.prepareWeather(data);
      expect(data.weather, isNull);
      expect(CourseApiService.indoorOnly(data), isFalse);
    });

    test('야외 장소 (카카오 업종 실측)', () {
      bool exposed(String name, String category) => CourseApiService.isWeatherExposed(_place(name, category));
      expect(exposed('창덕궁', '여행 > 관광,명소 > 문화유적 > 고궁,궁'), isTrue);
      expect(exposed('서울숲', '여행 > 공원 > 도시근린공원'), isTrue);
      expect(exposed('청계천', '여행 > 관광,명소 > 하천'), isTrue);
      expect(exposed('석촌호수 서호', '여행 > 관광,명소 > 호수'), isTrue);
      expect(exposed('익선동한옥거리', '여행 > 관광,명소 > 테마거리'), isTrue);
      expect(exposed('서울대공원', '여행 > 관광,명소 > 테마파크'), isTrue);
      expect(exposed('서울어린이대공원 동물원', '여행 > 관광,명소 > 동물원'), isTrue);
      expect(exposed('서울식물원', '여행 > 관광,명소 > 수목원,식물원'), isTrue);
      expect(exposed('노들섬', '여행 > 관광,명소 > 섬 > 섬(내륙)'), isTrue);
      expect(exposed('난지캠핑장', '여행 > 숙박 > 야영,캠핑장'), isTrue);
      expect(exposed('잠실야구장', '스포츠,레저 > 야구 > 야구장 > 프로야구장'), isTrue);
      // 실내
      expect(exposed('롯데월드 어드벤처', '여행 > 관광,명소 > 테마파크'), isFalse);
      expect(exposed('주렁주렁 영등포점', '여행 > 관광,명소 > 동물원 > 실내동물원'), isFalse);
      expect(exposed('N서울타워', '여행 > 관광,명소 > 전망대'), isFalse);
      expect(exposed('코엑스 아쿠아리움', '문화,예술 > 문화시설 > 아쿠아리움'), isFalse);
      expect(exposed('국립중앙박물관', '문화,예술 > 문화시설 > 박물관'), isFalse);
      expect(exposed('스트라이크볼링장', '스포츠,레저 > 볼링장'), isFalse);
      expect(exposed('골프존파크', '스포츠,레저 > 골프 > 골프연습장 > 스크린골프연습장 > 골프존파크'), isFalse);
    });

    test('실내 검색어: 그 시각에 여는 것, 누구와에 맞는 것만', () {
      final day = flow();
      final afternoon = CourseApiService.indoorActivityQueries(day, at: DateTime(2026, 12, 8, 14), stayMinutes: 60);
      expect(afternoon, ['전시', '보드게임카페', '방탈출', '볼링장']);
      // 저녁엔 전시가 닫는다
      final evening = CourseApiService.indoorActivityQueries(day, at: DateTime(2026, 12, 8, 19), stayMinutes: 60);
      expect(evening, isNot(contains('전시')));
      expect(evening, hasLength(4));
      // 부모님과는 방탈출·보드게임·오락실·노래방을 빼고
      final parents = flow()..withWhom.add('부모님');
      final withParents = CourseApiService.indoorActivityQueries(parents, at: DateTime(2026, 12, 8, 14), stayMinutes: 60);
      expect(withParents, isNot(contains('방탈출')));
      expect(withParents, isNot(contains('보드게임카페')));
      expect(withParents, contains('전시'));
    });

    test('코스 안내 한 줄: 실내로 골랐는지, 야외가 남았는지', () {
      final data = flow()
        ..weather = _weather([_hour(18, pop: 80, code: 61, temp: 5)]);
      expect(
        CourseApiService.weatherNotice(data, _place('스트라이크볼링장', '스포츠,레저 > 볼링장')),
        '비 예보(80%)가 있어서 활동은 실내로 골랐어요. 장소 사이는 걸어가니 우산을 챙기세요',
      );
      expect(
        CourseApiService.weatherNotice(data, _place('경복궁', '여행 > 관광,명소 > 문화유적 > 고궁,궁')),
        '비 예보(80%)가 있어서 실내 활동을 찾았는데 근처에 없어 경복궁을 넣었어요. 장소 사이는 걸어가니 우산을 챙기세요',
      );
      expect(CourseApiService.weatherNotice(data, null), '약속 시간에 비 예보(80%)가 있어요. 장소 사이는 걸어가니 우산을 챙기세요');
      data.weather = null;
      expect(CourseApiService.weatherNotice(data, null), isNull);
      // 맑으면 안내 없음
      data.weather = _weather([_hour(18, pop: 0, code: 0, temp: 12)]);
      expect(CourseApiService.weatherNotice(data, _place('서울숲', '여행 > 공원')), isNull);
    });

    test('AI에게 전하는 날씨 한 줄', () {
      final rain = _weather([_hour(18, pop: 70, code: 61, temp: 3, pm10: 20), _hour(19, pop: 50, code: 61, temp: 6)]);
      expect(AiCourseService.weatherLine(rain), '비 70% · 3~6°, 미세먼지 좋음 (야외 활동은 피하고 실내 위주로)');
      final clear = _weather([_hour(14, pop: 0, code: 0, temp: 12)]);
      expect(AiCourseService.weatherLine(clear), '맑음 · 12°');
    });

    test('비 오는 날은 한강공원에 가려고 활동 순서를 바꾸지 않는다', () {
      final data = flow()
        ..transportMode = TransportMode.transit
        ..activities.add('산책');
      final order = ['활동', '식사', '카페'];
      data.weather = _weather([_hour(18, pop: 90, code: 63, temp: 4)]);
      expect(CourseApiService.hanRiverOrder(data, order, (126.9105, 37.5559)), order);
    });
  });
}

