import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/models.dart';
import '../models/weather.dart';
import '../utils/kst.dart';

/// 약속 시간의 날씨·미세먼지 예보 (docs/specs/weather.md)
///
/// Open-Meteo를 쓴다. 키가 필요 없고 무료(하루 1만 번까지)이며, 시간별 예보가 16일 뒤까지,
/// 미세먼지(PM10·PM2.5)는 5일 뒤까지 나온다. 출처를 밝혀야 해서(CC BY 4.0) 날씨를 보여 주는 곳에
/// [CourseWeather.source]를 작게 적는다.
/// (기상청 단기예보·에어코리아는 공공데이터포털 활용 신청과 키가 따로 필요해 지금은 쓰지 않는다)
///
/// - 같은 동네(약 5km)·같은 날짜는 30분 동안 다시 묻지 않는다 (실패는 2분).
/// - 지난 시각이거나 16일보다 먼 약속은 묻지 않고 null.
/// - 6초 안에 답이 없거나 실패하면 null (코스는 날씨 없이 그대로 만든다).
class WeatherService {
  WeatherService._();
  static final WeatherService instance = WeatherService._();

  /// 예보를 실제로 받아 오는지. `flutter test`에서는 끈다 (엔진 테스트의 가짜 HTTP는 모든 주소에 답해서
  /// 날씨를 묻는 것만으로 검색 횟수가 달라진다). 날씨 테스트는 켜고 자기 가짜 HTTP를 넣는다.
  static bool live = _notUnderTest();

  /// 테스트에서 예보를 정해 줄 때. 있으면 [live]와 상관없이 이것만 쓴다.
  @visibleForTesting
  static CourseWeather? Function(double lat, double lng, DateTime from, DateTime to)? fake;

  /// 예보가 나오는 날 수 (오늘 포함)
  static const int forecastDays = 16;

  /// 미세먼지 예보가 나오는 날 수 (오늘 포함)
  static const int airDays = 5;

  static const Duration timeout = Duration(seconds: 6);
  static const Duration okTtl = Duration(minutes: 30);
  static const Duration failTtl = Duration(minutes: 2);

  static const String forecastHost = 'api.open-meteo.com';
  static const String airHost = 'air-quality-api.open-meteo.com';

  final Map<String, _Cached> _cache = {};
  final Map<String, Future<List<HourWeather>?>> _pending = {};

  static bool _notUnderTest() {
    if (kIsWeb) return true;
    try {
      return !Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return true;
    }
  }

  /// 테스트용: 모아 둔 예보를 지운다
  @visibleForTesting
  void clearCache() {
    _cache.clear();
    _pending.clear();
  }

  /// 코스 흐름(만나는 곳·날짜·시작 시각·시간)의 날씨. 만나는 곳이나 날짜를 아직 안 골랐으면 null.
  Future<CourseWeather?> forFlow(CourseFlowData data) {
    final loc = data.meetingLocation;
    final window = windowOf(data);
    if (loc == null || window == null) return Future.value(null);
    return forWindow(lat: loc.y, lng: loc.x, from: window.$1, to: window.$2);
  }

  /// 약속(만나는 곳 약 5km 칸·시작·끝)을 나타내는 글자. 만나는 곳이나 날짜가 없으면 null.
  /// [CourseFlowData.weatherFor]와 견주어 약속이 바뀌었는지 본다.
  static String? keyOf(CourseFlowData data) {
    final loc = data.meetingLocation;
    final window = windowOf(data);
    if (loc == null || window == null) return null;
    return '${(loc.y * 20).round()},${(loc.x * 20).round()}|${window.$1.toIso8601String()}|${window.$2.toIso8601String()}';
  }

  /// 코스 흐름의 약속 시간 (시작, 끝). 날짜가 없으면 null
  static (DateTime, DateTime)? windowOf(CourseFlowData data) {
    final date = data.date;
    if (date == null) return null;
    final from = DateTime(date.year, date.month, date.day, data.startTime.hour, data.startTime.minute);
    final hours = data.durationHours < 1 ? 1 : data.durationHours;
    return (from, from.add(Duration(hours: hours)));
  }

  /// [lat]·[lng] 근처의 [from]~[to] (한국 시각) 날씨. 못 받으면 null.
  Future<CourseWeather?> forWindow({
    required double lat,
    required double lng,
    required DateTime from,
    required DateTime to,
  }) async {
    final f = fake;
    if (f != null) return f(lat, lng, from, to);
    if (!live) return null;
    if (!to.isAfter(from)) return null;
    final now = Kst.now();
    if (!to.isAfter(now)) return null; // 이미 지난 약속
    final today = DateTime(now.year, now.month, now.day);
    final lastDay = today.add(const Duration(days: forecastDays - 1));
    final startDay = _day(from.isBefore(now) ? now : from);
    final endDay = _day(to.subtract(const Duration(minutes: 1)));
    if (startDay.isAfter(lastDay)) return null; // 아직 예보가 없는 날
    final cappedEnd = endDay.isAfter(lastDay) ? lastDay : endDay;

    final hours = await _hours(lat, lng, startDay, cappedEnd, today);
    if (hours == null) return null;
    return cut(hours, from, to);
  }

  /// 시간별 예보 중 [from]~[to]에 걸치는 시간만 모아 [CourseWeather]로. 하나도 없으면 null.
  static CourseWeather? cut(List<HourWeather> hours, DateTime from, DateTime to) {
    final inside = [
      for (final h in hours)
        if (h.time.isBefore(to) && h.time.add(const Duration(hours: 1)).isAfter(from)) h,
    ]..sort((a, b) => a.time.compareTo(b.time));
    if (inside.isEmpty) return null;
    return CourseWeather(from: from, to: to, hours: inside);
  }

  static DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

  static String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<List<HourWeather>?> _hours(double lat, double lng, DateTime startDay, DateTime endDay, DateTime today) {
    // 약 5km 칸으로 묶는다 (예보 격자도 그 정도라 더 잘게 물어도 같은 답)
    final la = (lat * 20).round() / 20;
    final ln = (lng * 20).round() / 20;
    final key = '$la,$ln|${_date(startDay)}|${_date(endDay)}';
    final cached = _cache[key];
    if (cached != null && DateTime.now().difference(cached.at) < (cached.hours == null ? failTtl : okTtl)) {
      return Future.value(cached.hours);
    }
    final pending = _pending[key];
    if (pending != null) return pending;
    final future = _fetch(la, ln, startDay, endDay, today).then((hours) {
      _cache[key] = _Cached(hours, DateTime.now());
      _pending.remove(key);
      return hours;
    });
    _pending[key] = future;
    return future;
  }

  Future<List<HourWeather>?> _fetch(double lat, double lng, DateTime startDay, DateTime endDay, DateTime today) async {
    final lastAirDay = today.add(const Duration(days: airDays - 1));
    final wantsAir = !startDay.isAfter(lastAirDay);
    final airEnd = endDay.isAfter(lastAirDay) ? lastAirDay : endDay;
    final results = await Future.wait([
      _getJson(forecastUri(lat, lng, startDay, endDay)),
      wantsAir ? _getJson(airUri(lat, lng, startDay, airEnd)) : Future.value(null),
    ]);
    final forecast = results[0];
    if (forecast == null) return null;
    final hours = parse(forecast, results[1]);
    return hours.isEmpty ? null : hours;
  }

  static Uri forecastUri(double lat, double lng, DateTime startDay, DateTime endDay) => Uri.https(forecastHost, '/v1/forecast', {
        'latitude': lat.toStringAsFixed(4),
        'longitude': lng.toStringAsFixed(4),
        'hourly': 'temperature_2m,apparent_temperature,precipitation_probability,precipitation,weather_code',
        'timezone': 'Asia/Seoul',
        'start_date': _date(startDay),
        'end_date': _date(endDay),
      });

  static Uri airUri(double lat, double lng, DateTime startDay, DateTime endDay) => Uri.https(airHost, '/v1/air-quality', {
        'latitude': lat.toStringAsFixed(4),
        'longitude': lng.toStringAsFixed(4),
        'hourly': 'pm10,pm2_5',
        'timezone': 'Asia/Seoul',
        'start_date': _date(startDay),
        'end_date': _date(endDay),
      });

  Future<Map<String, dynamic>?> _getJson(Uri uri) async {
    try {
      final res = await http.get(uri).timeout(timeout);
      if (res.statusCode != 200) {
        debugPrint('날씨 예보 실패 ${res.statusCode} (${uri.host}): ${res.body.length > 200 ? res.body.substring(0, 200) : res.body}');
        return null;
      }
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (e) {
      debugPrint('날씨 예보 실패 (${uri.host}): $e');
      return null;
    }
  }

  /// Open-Meteo 답(예보, 미세먼지) → 시간별 예보. 시각은 timezone=Asia/Seoul이라 시간대 없는 한국 시각이다.
  /// 미세먼지 답은 없어도 된다 (같은 시각끼리 붙인다).
  static List<HourWeather> parse(Map<String, dynamic> forecast, [Map<String, dynamic>? air]) {
    final hourly = forecast['hourly'];
    if (hourly is! Map) return const [];
    final times = hourly['time'];
    if (times is! List) return const [];

    final pm10 = <DateTime, double>{};
    final pm25 = <DateTime, double>{};
    final airHourly = air?['hourly'];
    if (airHourly is Map && airHourly['time'] is List) {
      final at = airHourly['time'] as List;
      for (var i = 0; i < at.length; i++) {
        final t = _time(at[i]);
        if (t == null) continue;
        final a = _num(airHourly['pm10'], i);
        final b = _num(airHourly['pm2_5'], i);
        if (a != null) pm10[t] = a;
        if (b != null) pm25[t] = b;
      }
    }

    final out = <HourWeather>[];
    for (var i = 0; i < times.length; i++) {
      final t = _time(times[i]);
      if (t == null) continue;
      out.add(HourWeather(
        time: t,
        temp: _num(hourly['temperature_2m'], i),
        feelsLike: _num(hourly['apparent_temperature'], i),
        rainChance: _num(hourly['precipitation_probability'], i)?.round(),
        precip: _num(hourly['precipitation'], i),
        code: _num(hourly['weather_code'], i)?.round(),
        pm10: pm10[t],
        pm25: pm25[t],
      ));
    }
    return out;
  }

  static DateTime? _time(Object? v) {
    if (v is! String) return null;
    final t = DateTime.tryParse(v);
    if (t == null) return null;
    // 시간대가 붙어 오면 한국 시각으로 (timezone=Asia/Seoul이면 붙지 않는다)
    return t.isUtc ? Kst.fromInstant(t) : t;
  }

  static double? _num(Object? list, int i) {
    if (list is! List || i >= list.length) return null;
    final v = list[i];
    if (v is num) return v.toDouble();
    return null;
  }
}

class _Cached {
  final List<HourWeather>? hours;
  final DateTime at;
  const _Cached(this.hours, this.at);
}
