import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;

import '../utils/kst.dart';

// 다녀온 코스 기억하기 (2026-12-03 시안 '다녀온 코스 기억하기' 9장을 앱에 넣음)
// - 일정 다음 날부터 3일 동안 홈에서 한 번만 묻는다: 좋았어요 / 아쉬웠어요 / 안 갔어요. 안 누르면 아무것도 바뀌지 않는다.
// - 좋았어요는 한 번 누르면 끝. 아쉬웠어요만 장소마다 묻는다.
// - 후기는 내 일정 문서(schedules/{id}.visit)에 적는다. 모임 코스도 참여자마다 자기 일정 문서라 나만 본다.
// - 아쉬웠던 가게만 users/{uid}.skipPlaces에 모아 다음 혼자 코스에서 그 가게 하나만 뺀다 (같은 업종·체인은 그대로).
//   AI에게는 기록을 보내지 않는다: 후보를 찾은 뒤 코드가 먼저 빼서 AI는 그 가게를 보지도 않는다.
// - 도보 길찾기로 도착한 곳은 도착 시각만 적는다 (위치를 따로 모으지 않는다).
// 저장 위치가 내 일정·내 회원 문서라서 보안 규칙(firestore.rules)은 바꾸지 않아도 된다.

/// 코스 전체 후기
enum CourseVerdict {
  liked('좋았어요'),
  disliked('아쉬웠어요'),
  skipped('안 갔어요');

  const CourseVerdict(this.label);

  final String label;

  static CourseVerdict? parse(Object? value) {
    for (final verdict in values) {
      if (verdict.name == value) return verdict;
    }
    return null;
  }
}

/// 장소 하나의 후기
enum PlaceVerdict {
  good('좋았어요'),
  bad('아쉬웠어요'),
  notVisited('안 갔어요');

  const PlaceVerdict(this.label);

  final String label;

  static PlaceVerdict? parse(Object? value) {
    for (final verdict in values) {
      if (verdict.name == value) return verdict;
    }
    return null;
  }
}

/// 다녀온 장소를 알아보는 열쇠. 카카오 가게 번호가 있으면 'k번호', 없으면 'n이름'(띄어쓰기·기호 뺌).
/// 같은 가게를 다음 추천 후보(카카오 검색 결과)에서 찾을 때도 이 열쇠로 맞춘다.
/// 글자·숫자만 남겨서 Firestore 필드 이름으로 그대로 쓸 수 있다.
class VisitPlaceKey {
  VisitPlaceKey._();

  static final RegExp _kakaoId = RegExp(r'place\.map\.kakao\.com/(?:m/)?(\d+)');

  /// 카카오맵 가게 링크의 가게 번호 (예: http://place.map.kakao.com/26338954 → 26338954). 없으면 null
  static String? kakaoIdOf(String placeUrl) => _kakaoId.firstMatch(placeUrl)?.group(1);

  /// 저장된 코스 장소의 열쇠
  static String of({required String name, String placeUrl = ''}) {
    final id = kakaoIdOf(placeUrl);
    return id != null ? 'k$id' : 'n${normalizeName(name)}';
  }

  /// 카카오 검색 결과의 열쇠
  static String ofKakao({required String id, required String name}) =>
      id.isNotEmpty ? 'k$id' : 'n${normalizeName(name)}';

  /// 이름 비교용: 글자·숫자만, 영어는 소문자로
  static String normalizeName(String name) =>
      name.replaceAll(RegExp(r'[^0-9A-Za-z가-힣]'), '').toLowerCase();
}

/// 후기를 묻는 장소 하나 (일정의 코스 장소에서 만든다)
class VisitStop {
  final String key;
  final String name;

  /// 식사·카페·활동·술집
  final String category;

  /// '18:00 ~ 19:20'
  final String timeRange;

  /// 동네 (예: 연남동). 모르면 빈 글자
  final String area;

  const VisitStop({
    required this.key,
    required this.name,
    required this.category,
    required this.timeRange,
    this.area = '',
  });

  /// [location]: 저장된 장소 정보의 주소 부분 (예: "서울 마포구 연남동 239-49")
  factory VisitStop.of({
    required String name,
    required String category,
    required String timeRange,
    String placeUrl = '',
    String location = '',
  }) =>
      VisitStop(
        key: VisitPlaceKey.of(name: name, placeUrl: placeUrl),
        name: name,
        category: category,
        timeRange: timeRange,
        area: areaOf(location),
      );

  /// 주소에서 동네 이름: '동'·'가'로 끝나는 첫 낱말, 없으면 '구'로 끝나는 낱말 (예: "서울 성동구 성수동2가 1" → 성수동2가)
  static String areaOf(String location) {
    final words = location.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    for (final w in words) {
      if (RegExp(r'^[가-힣0-9]+(동|동\d*가|가)$').hasMatch(w) && w.length >= 2) return w;
    }
    for (final w in words) {
      if (RegExp(r'^[가-힣]+구$').hasMatch(w)) return w;
    }
    return '';
  }
}

/// 일정 하나의 다녀온 기록 (schedules/{id}.visit)
class VisitRecord {
  /// 코스 전체 후기. null이면 아직 남기지 않았다.
  final CourseVerdict? course;

  /// 장소마다 고른 후기 (열쇠: [VisitPlaceKey])
  final Map<String, PlaceVerdict> places;

  /// 도보 길찾기로 도착한 시각 (한국 시각, 열쇠: [VisitPlaceKey])
  final Map<String, DateTime> arrivals;

  const VisitRecord({
    this.course,
    this.places = const {},
    this.arrivals = const {},
  });

  static const VisitRecord empty = VisitRecord();

  bool get answered => course != null;

  /// 지울 것이 있는지 (후기나 도착 기록)
  bool get hasAnything => answered || places.isNotEmpty || arrivals.isNotEmpty;

  /// 장소 후기: 직접 고른 것, 없으면 코스 전체를 좋았다고 했을 때 좋았던 곳으로 본다 (좋았어요는 한 번 눌러 끝나서)
  PlaceVerdict? placeVerdict(String key) =>
      places[key] ?? (course == CourseVerdict.liked ? PlaceVerdict.good : null);

  /// 남긴 후기(코스·장소)가 같은지 (도착 기록은 보지 않는다)
  bool sameAnswer(VisitRecord other) =>
      course == other.course &&
      places.length == other.places.length &&
      places.entries.every((e) => other.places[e.key] == e.value);

  VisitRecord copyWith({
    CourseVerdict? course,
    bool clearCourse = false,
    Map<String, PlaceVerdict>? places,
    Map<String, DateTime>? arrivals,
  }) =>
      VisitRecord(
        course: clearCourse ? null : (course ?? this.course),
        places: places ?? this.places,
        arrivals: arrivals ?? this.arrivals,
      );

  factory VisitRecord.fromMap(Object? raw) {
    if (raw is! Map) return empty;
    final places = <String, PlaceVerdict>{};
    final rawPlaces = raw['places'];
    if (rawPlaces is Map) {
      rawPlaces.forEach((key, value) {
        final verdict = PlaceVerdict.parse(value);
        if (verdict != null) places[key.toString()] = verdict;
      });
    }
    final arrivals = <String, DateTime>{};
    final rawArrivals = raw['arrivals'];
    if (rawArrivals is Map) {
      rawArrivals.forEach((key, value) {
        if (value is Timestamp) arrivals[key.toString()] = Kst.fromTimestamp(value);
      });
    }
    return VisitRecord(
      course: CourseVerdict.parse(raw['course']),
      places: places,
      arrivals: arrivals,
    );
  }

  /// 장소 후기로 코스 전체 후기를 정한다: 아쉬운 곳이 하나라도 있으면 아쉬웠어요, 좋았던 곳이 있으면 좋았어요,
  /// 모두 안 갔으면 안 갔어요. 하나도 안 골랐으면 null.
  static CourseVerdict? courseFrom(Map<String, PlaceVerdict> places) {
    if (places.isEmpty) return null;
    if (places.values.contains(PlaceVerdict.bad)) return CourseVerdict.disliked;
    if (places.values.contains(PlaceVerdict.good)) return CourseVerdict.liked;
    return CourseVerdict.skipped;
  }
}

/// 다음 코스에 다시 안 넣는 곳 (users/{uid}.skipPlaces.{열쇠})
class SkippedPlace {
  final String key;
  final String name;
  final String category;
  final String area;

  /// 아쉬웠다고 남긴 일정
  final String scheduleId;

  /// 다녀온 날 (모르면 null)
  final DateTime? visitedOn;

  /// 더한 때 (최근 것이 위로, 모르면 null)
  final DateTime? addedAt;

  const SkippedPlace({
    required this.key,
    required this.name,
    this.category = '',
    this.area = '',
    this.scheduleId = '',
    this.visitedOn,
    this.addedAt,
  });

  factory SkippedPlace.fromStop(VisitStop stop, {required String scheduleId, required DateTime visitedOn}) =>
      SkippedPlace(
        key: stop.key,
        name: stop.name,
        category: stop.category,
        area: stop.area,
        scheduleId: scheduleId,
        visitedOn: DateTime(visitedOn.year, visitedOn.month, visitedOn.day),
        addedAt: Kst.now(),
      );

  Map<String, dynamic> toMap() => {
        'name': name,
        'category': category,
        'area': area,
        'scheduleId': scheduleId,
        if (visitedOn != null) 'visitedOn': Kst.timestamp(visitedOn!),
        'addedAt': Kst.timestamp(addedAt ?? Kst.now()),
      };

  factory SkippedPlace.fromMap(String key, Map raw) => SkippedPlace(
        key: key,
        name: (raw['name'] ?? '').toString(),
        category: (raw['category'] ?? '').toString(),
        area: (raw['area'] ?? '').toString(),
        scheduleId: (raw['scheduleId'] ?? '').toString(),
        visitedOn: raw['visitedOn'] is Timestamp ? Kst.fromTimestamp(raw['visitedOn'] as Timestamp) : null,
        addedAt: raw['addedAt'] is Timestamp ? Kst.fromTimestamp(raw['addedAt'] as Timestamp) : null,
      );

  /// 추천 후보(카카오 검색 결과) 중 이 가게인지. 가게 번호를 알면 번호로만, 모르면 이름으로 맞춘다.
  /// (같은 체인의 다른 지점·같은 업종은 빼지 않는다)
  bool matches({required String id, required String name}) {
    if (key.startsWith('k')) return id.isNotEmpty && key == 'k$id';
    return key == 'n${VisitPlaceKey.normalizeName(name)}';
  }
}

/// 다녀온 기록 설정 (users/{uid}): 기록하기 켜짐 여부와 다시 안 넣는 곳
class VisitPrefs {
  /// 다녀온 곳 기록하기 (끄면 다음 날 묻지 않고 길찾기 도착도 적지 않는다). 기본은 켜짐.
  final bool recording;

  /// 다시 안 넣는 곳 (최근에 더한 곳이 위)
  final List<SkippedPlace> skipped;

  const VisitPrefs({this.recording = true, this.skipped = const []});

  static const VisitPrefs initial = VisitPrefs();

  factory VisitPrefs.fromUserDoc(Map<String, dynamic>? data) {
    final raw = data?['skipPlaces'];
    final skipped = <SkippedPlace>[
      if (raw is Map)
        for (final entry in raw.entries)
          if (entry.value is Map) SkippedPlace.fromMap(entry.key.toString(), entry.value as Map),
    ]..sort((a, b) {
        final at = a.addedAt;
        final bt = b.addedAt;
        if (at == null || bt == null) return at == null ? (bt == null ? 0 : 1) : -1;
        return bt.compareTo(at);
      });
    return VisitPrefs(recording: data?['visitRecording'] != false, skipped: skipped);
  }
}
