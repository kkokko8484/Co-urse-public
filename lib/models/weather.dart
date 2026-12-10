/// 날씨 예보 (docs/specs/weather.md). 시각은 모두 한국 시각([Kst]와 같은 벽시계 시각)이다.
///
/// 코스 시간(약속 시작 ~ 끝) 동안의 시간별 예보를 모아 두고,
/// - 화면에 보여 줄 한 줄("비 70% · 3~6°", "미세먼지 나쁨")과
/// - 활동 칸에서 야외(공원·거리·한강공원)를 뺄지([CourseWeather.concern])를 정한다.
library;

/// WMO 날씨 코드로 본 하늘. 뒤로 갈수록 궂다 (여러 시간 중 가장 궂은 것을 보여 준다).
enum Sky {
  clear('맑음'),
  partly('구름 조금'),
  cloudy('흐림'),
  fog('안개'),
  drizzle('이슬비'),
  rain('비'),
  snow('눈'),
  thunder('뇌우');

  const Sky(this.label);
  final String label;

  /// 비·눈이 내리는 하늘인지
  bool get wet => index >= Sky.drizzle.index;

  /// WMO 날씨 코드 → 하늘 (모르는 코드면 null). https://open-meteo.com/en/docs 의 WMO Weather interpretation codes
  static Sky? ofCode(int? code) {
    if (code == null) return null;
    if (code <= 1) return clear; // 0 맑음, 1 대체로 맑음
    if (code == 2) return partly;
    if (code == 3) return cloudy;
    if (code == 45 || code == 48) return fog;
    if (code >= 51 && code <= 57) return drizzle;
    if ((code >= 61 && code <= 67) || (code >= 80 && code <= 82)) return rain;
    if ((code >= 71 && code <= 77) || code == 85 || code == 86) return snow;
    if (code >= 95 && code <= 99) return thunder;
    return null;
  }
}

/// 미세먼지 등급 (환경부 기준). PM10: 좋음 ~30, 보통 ~80, 나쁨 ~150, 매우 나쁨 151~ (㎍/㎥)
/// PM2.5: 좋음 ~15, 보통 ~35, 나쁨 ~75, 매우 나쁨 76~
enum AirGrade {
  good('좋음'),
  normal('보통'),
  bad('나쁨'),
  veryBad('매우 나쁨');

  const AirGrade(this.label);
  final String label;

  bool get isBad => index >= bad.index;

  static AirGrade? ofPm10(double? v) {
    if (v == null || v < 0) return null;
    if (v <= 30) return good;
    if (v <= 80) return normal;
    if (v <= 150) return bad;
    return veryBad;
  }

  static AirGrade? ofPm25(double? v) {
    if (v == null || v < 0) return null;
    if (v <= 15) return good;
    if (v <= 35) return normal;
    if (v <= 75) return bad;
    return veryBad;
  }

  /// 둘 중 더 나쁜 등급 (하나만 알면 그것)
  static AirGrade? worst(AirGrade? a, AirGrade? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.index >= b.index ? a : b;
  }
}

/// 야외 활동을 피할 이유. 앞에 있을수록 먼저 본다 (비·눈 > 미세먼지 > 추위·더위).
enum WeatherConcern { rain, snow, dust, cold, heat }

/// 한 시간의 예보
class HourWeather {
  /// 그 시간의 시작 (한국 시각, 정시)
  final DateTime time;

  /// 기온 (°C)
  final double? temp;

  /// 체감 온도 (°C)
  final double? feelsLike;

  /// 강수 확률 (%). 모르면 null
  final int? rainChance;

  /// 1시간 강수량 (mm, 눈은 녹인 양)
  final double? precip;

  /// WMO 날씨 코드
  final int? code;

  /// 미세먼지·초미세먼지 (㎍/㎥). 예보가 없는 날(5일 뒤 등)은 null
  final double? pm10;
  final double? pm25;

  const HourWeather({
    required this.time,
    this.temp,
    this.feelsLike,
    this.rainChance,
    this.precip,
    this.code,
    this.pm10,
    this.pm25,
  });

  Sky? get sky => Sky.ofCode(code);

  /// 비·눈이 올 것 같은 시간인지.
  /// 강수 확률을 알면: 60% 이상이거나, 40% 이상이면서 비·눈 코드이거나 0.5mm 이상.
  /// 확률을 모르면: 비·눈 코드이거나 0.5mm 이상. (약한 비 예보만으로 야외를 빼지 않게)
  bool get wet {
    final wetCode = sky?.wet ?? false;
    final mm = precip ?? 0;
    final pop = rainChance;
    if (pop == null) return wetCode || mm >= 0.5;
    return pop >= 60 || (pop >= 40 && (wetCode || mm >= 0.5));
  }

  /// 눈이 올 것 같은 시간인지 (비·눈 중 눈 코드이거나 기온이 0° 이하인데 내리는 것)
  bool get snowy => wet && (sky == Sky.snow || (sky?.wet == true && (temp ?? 10) <= 0));

  AirGrade? get air => AirGrade.worst(AirGrade.ofPm10(pm10), AirGrade.ofPm25(pm25));
}

/// 코스 시간 동안의 날씨 ([from] 이상 [to] 미만에 걸치는 시간들)
class CourseWeather {
  final DateTime from;
  final DateTime to;

  /// 시간 순서대로. 비어 있지 않다 ([WeatherService]가 비면 null을 돌려준다)
  final List<HourWeather> hours;

  /// 예보 출처 (화면 아래 작은 글씨)
  final String source;

  /// 아주 추운·더운 날로 볼 체감 온도
  static const double coldFeels = -10;
  static const double hotFeels = 33;

  const CourseWeather({
    required this.from,
    required this.to,
    required this.hours,
    this.source = 'Open-Meteo',
  });

  /// 비·눈이 올 것 같은 시간들
  List<HourWeather> get wetHours => [for (final h in hours) if (h.wet) h];

  /// 가장 높은 강수 확률 (모르면 null)
  int? get maxRainChance {
    int? best;
    for (final h in hours) {
      final p = h.rainChance;
      if (p != null && (best == null || p > best)) best = p;
    }
    return best;
  }

  double? _min(double? Function(HourWeather) of) {
    double? out;
    for (final h in hours) {
      final v = of(h);
      if (v != null && (out == null || v < out)) out = v;
    }
    return out;
  }

  double? _max(double? Function(HourWeather) of) {
    double? out;
    for (final h in hours) {
      final v = of(h);
      if (v != null && (out == null || v > out)) out = v;
    }
    return out;
  }

  double? get minTemp => _min((h) => h.temp);
  double? get maxTemp => _max((h) => h.temp);
  double? get minFeels => _min((h) => h.feelsLike) ?? minTemp;
  double? get maxFeels => _max((h) => h.feelsLike) ?? maxTemp;

  /// 코스 시간 중 가장 나쁜 미세먼지 등급 (예보가 없으면 null)
  AirGrade? get air {
    AirGrade? worst;
    for (final h in hours) {
      worst = AirGrade.worst(worst, h.air);
    }
    return worst;
  }

  /// 야외 활동을 피할 이유 (없으면 null). docs/specs/weather.md 판단 기준
  WeatherConcern? get concern {
    final wet = wetHours;
    if (wet.isNotEmpty) return wet.any((h) => h.snowy) ? WeatherConcern.snow : WeatherConcern.rain;
    if (air?.isBad ?? false) return WeatherConcern.dust;
    final lo = minFeels;
    if (lo != null && lo <= coldFeels) return WeatherConcern.cold;
    final hi = maxFeels;
    if (hi != null && hi >= hotFeels) return WeatherConcern.heat;
    return null;
  }

  /// 야외(공원·거리·한강공원)를 피할 날씨인지
  bool get avoidOutdoor => concern != null;

  /// 보여 줄 하늘. 비·눈이 올 것 같으면 그 하늘, 아니면 비 코드가 있어도 '흐림'까지만 (경고 없이 '비'라고 쓰지 않게)
  Sky? get sky {
    final c = concern;
    if (c == WeatherConcern.snow) return Sky.snow;
    if (c == WeatherConcern.rain) {
      final wet = wetHours.map((h) => h.sky).whereType<Sky>().where((s) => s.wet);
      if (wet.any((s) => s == Sky.thunder)) return Sky.thunder;
      return Sky.rain;
    }
    Sky? worst;
    for (final h in hours) {
      var s = h.sky;
      if (s == null) continue;
      if (s.wet) s = Sky.cloudy;
      if (worst == null || s.index > worst.index) worst = s;
    }
    return worst;
  }

  /// "3~6°" (같으면 "5°", 모르면 빈 글자)
  String get tempLabel {
    final lo = minTemp;
    final hi = maxTemp;
    if (lo == null || hi == null) return '';
    final a = lo.round();
    final b = hi.round();
    return a == b ? '$a°' : '$a~$b°';
  }

  /// 비·눈일 때 "비 70%"(확률을 모르면 "비 예보"), 아니면 하늘
  String get skyLabel {
    final c = concern;
    if (c == WeatherConcern.rain || c == WeatherConcern.snow) {
      final word = c == WeatherConcern.snow ? '눈' : '비';
      final pop = maxRainChance;
      return pop != null && pop > 0 ? '$word $pop%' : '$word 예보';
    }
    return sky?.label ?? '';
  }

  /// 한 줄: "비 70% · 3~6°"
  String get headline => [skyLabel, tempLabel].where((s) => s.isNotEmpty).join(' · ');

  /// "미세먼지 나쁨" (예보가 없으면 null)
  String? get airLabel {
    final a = air;
    return a == null ? null : '미세먼지 ${a.label}';
  }

  /// 무엇 때문인지 짧게: "비 예보(70%)가 있어서" / "미세먼지가 나쁠 것 같아서" 등
  String? get _because {
    final pop = maxRainChance;
    final popText = pop != null && pop > 0 ? '($pop%)' : '';
    return switch (concern) {
      WeatherConcern.rain => '비 예보$popText가 있어서',
      WeatherConcern.snow => '눈 예보$popText가 있어서',
      WeatherConcern.dust => '미세먼지가 나쁠 것 같아서',
      WeatherConcern.cold => '체감 ${minFeels!.round()}°로 많이 추울 것 같아서',
      WeatherConcern.heat => '체감 ${maxFeels!.round()}°로 많이 더울 것 같아서',
      null => null,
    };
  }

  /// 챙길 것 한마디
  String get tip => switch (concern) {
        WeatherConcern.rain || WeatherConcern.snow => '장소 사이는 걸어가니 우산을 챙기세요',
        WeatherConcern.dust => '마스크를 챙기세요',
        WeatherConcern.cold => '따뜻하게 입고 오세요',
        WeatherConcern.heat => '물을 챙기고 그늘로 다니세요',
        null => '',
      };

  /// 코스 안내 한 줄. 날씨가 괜찮으면 null.
  /// - [droppedOutdoor]: 활동 칸 후보에서 야외를 뺐는지 → "… 활동은 실내로 골랐어요"
  /// - [keptOutdoor]: 실내 활동이 없어 야외 활동을 그대로 넣었으면 그 이름 → "… 근처에 실내 활동이 없어 ○○을 넣었어요"
  /// - 둘 다 아니면 날씨와 챙길 것만
  String? notice({bool droppedOutdoor = false, String? keptOutdoor}) {
    final because = _because;
    if (because == null) return null;
    if (keptOutdoor != null && keptOutdoor.isNotEmpty) {
      return '$because 실내 활동을 찾았는데 근처에 없어 $keptOutdoor${objectParticle(keptOutdoor)} 넣었어요. $tip';
    }
    if (droppedOutdoor) return '$because 활동은 실내로 골랐어요. $tip';
    final short = switch (concern) {
      WeatherConcern.rain => '약속 시간에 비 예보${maxRainChance != null && maxRainChance! > 0 ? '($maxRainChance%)' : ''}가 있어요',
      WeatherConcern.snow => '약속 시간에 눈 예보${maxRainChance != null && maxRainChance! > 0 ? '($maxRainChance%)' : ''}가 있어요',
      WeatherConcern.dust => '약속 시간에 미세먼지가 나쁠 것 같아요',
      WeatherConcern.cold => '약속 시간에 체감 ${minFeels!.round()}°로 많이 추울 것 같아요',
      WeatherConcern.heat => '약속 시간에 체감 ${maxFeels!.round()}°로 많이 더울 것 같아요',
      null => '',
    };
    return '$short. $tip';
  }

  /// 을/를 (받침이 있으면 '을'). 한글이 아니면 '을(를)'처럼 쓰지 않고 '를'
  static String objectParticle(String word) {
    final trimmed = word.trim();
    if (trimmed.isEmpty) return '를';
    final last = trimmed.codeUnitAt(trimmed.length - 1);
    if (last < 0xAC00 || last > 0xD7A3) return '를';
    return (last - 0xAC00) % 28 == 0 ? '를' : '을';
  }
}
