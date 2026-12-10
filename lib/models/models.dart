import 'package:flutter/material.dart';

import '../data/food_catalog.dart';
import '../data/survey_values.dart';
import '../services/place_conditions.dart';
import 'transport.dart';
import 'weather.dart';

/// 코스 생성 모드: 혼자(상황 기반) / 친구들과 함께
enum FlowMode { solo, friends }

/// 친구 초대 목업 데이터
class FriendInfo {
  final String name;
  final bool isMe;
  const FriendInfo(this.name, {this.isMe = false});
}

/// 검색 또는 현재 위치로 고른 장소
class SelectedLocation {
  final String displayName;
  final String address;
  final double x;
  final double y;

  const SelectedLocation({
    required this.displayName,
    required this.address,
    required this.x,
    required this.y,
  });

  Map<String, dynamic> toMap() => {
        'displayName': displayName,
        'address': address,
        'x': x,
        'y': y,
      };

  static SelectedLocation? fromMap(Map<String, dynamic> map) {
    final x = (map['x'] as num?)?.toDouble();
    final y = (map['y'] as num?)?.toDouble();
    if (x == null || y == null) return null;

    return SelectedLocation(
      displayName: map['displayName']?.toString() ?? '',
      address: map['address']?.toString() ?? '',
      x: x,
      y: y,
    );
  }
}

/// 사용자가 취향 선택 단계에서 누적하는 데이터
/// AI 맞춤 후기 요약에 쓰는 약속 정보 (설문 답). 추천 화면과 일정 상세에서 만든다.
class ReviewContext {
  final List<String> withWhom;
  final String? situation;

  /// 칸별 자리 조건 ([PlaceConditions] 저장 값, 2026-12-03 분위기 대신)
  final List<String> conditions;
  final List<String> priorities;
  final List<String> avoidFactors;

  /// 모임 코스면 모임 id (모두의 설문 답을 합쳐서 쓴다)
  final String? groupSessionId;

  const ReviewContext({
    this.withWhom = const [],
    this.situation,
    this.conditions = const [],
    this.priorities = const [],
    this.avoidFactors = const [],
    this.groupSessionId,
  });

  // 2026-11-24 버그 점검 L4: '누구와'·'상황'에 직접 적은 말도 후기 요약에 쓰이게 라벨을 넘긴다.
  // (예: [친구, 기타] + "동호회 사람들" → [친구, 동호회 사람들], 기타 + "부모님 생신" → "부모님 생신")
  factory ReviewContext.fromFlow(CourseFlowData data) => ReviewContext(
        withWhom: List.of(data.withWhomLabels),
        situation: data.situationLabel,
        conditions: data.activeConditions,
        priorities: List.of(data.priorities),
        avoidFactors: List.of(data.avoidFactors),
      );

  /// 캐시 구분용
  String get signature =>
      '$withWhom|$situation|$conditions|$priorities|$avoidFactors|$groupSessionId';
}

/// "이 장소로 코스 짜기"로 고른 가게 (카카오 검색 결과 그대로)
class StartPlace {
  final String id;
  final String name;
  final String categoryName;
  final String categoryGroupCode;
  final String addressName;
  final String roadAddressName;
  final String phone;
  final String placeUrl;
  final double x;
  final double y;

  /// 홈 '이번 주 근처 행사'에서 고른 행사의 기간·시간. 있으면 행사다:
  /// 가게가 아니라서 Google 정보를 찾지 않고, [imageUrl](포스터)과 [note]를 그대로 쓰며,
  /// 약속 날짜·시작 시각을 행사 기간·시간 안으로 막는다. ([EventWindow.check])
  final EventWindow? eventWindow;
  bool get isEvent => eventWindow != null;
  final String imageUrl;

  /// 1번 장소에 붙일 설명 (비어 있으면 "여기서 시작하기로 고른 곳이에요")
  final String note;

  /// 탐색 검색의 '다른 동네'(기준 위치에서 5km 밖)에서 고른 가게 (2026-12-09 시안 '이어지는 화면').
  /// 만나는 곳은 기준 위치 그대로 두고 이 가게까지 탈것으로 간다. 만나는 곳을 바꿔도 1번 장소로 남는다.
  /// (가까운 가게는 지금처럼 그 가게가 만나는 곳이고, 만나는 곳을 바꾸면 쓰지 않는다)
  final bool away;

  const StartPlace({
    required this.id,
    required this.name,
    required this.categoryName,
    required this.categoryGroupCode,
    required this.addressName,
    required this.roadAddressName,
    required this.phone,
    required this.placeUrl,
    required this.x,
    required this.y,
    this.eventWindow,
    this.imageUrl = '',
    this.note = '',
    this.away = false,
  });

  /// [away]만 바꾼 복사본 (모임 '이 장소로 코스 짜기'는 만나는 곳과 떨어져 있어도 1번, 2026-12-10)
  StartPlace copyWith({bool? away}) => StartPlace(
        id: id,
        name: name,
        categoryName: categoryName,
        categoryGroupCode: categoryGroupCode,
        addressName: addressName,
        roadAddressName: roadAddressName,
        phone: phone,
        placeUrl: placeUrl,
        x: x,
        y: y,
        eventWindow: eventWindow,
        imageUrl: imageUrl,
        note: note,
        away: away ?? this.away,
      );
}

/// 행사 기간과 시간 (홈 '이번 주 근처 행사'로 만든 코스). 행사가 코스 1번 장소라서
/// 약속 날짜는 기간 안, 시작 시각은 행사 시간 안이어야 한다. 시간은 공공데이터의 안내 글(예: "매일 19:00~23:00",
/// "금요일 19:30, 토·일요일 15:00", "10:00~18:00 (월요일 휴관)")에서 읽을 수 있는 만큼만 읽는다.
class EventWindow {
  final String title;

  /// 첫날·마지막 날 (날짜만)
  final DateTime start;
  final DateTime end;

  /// 시간 안내 원문 (없으면 빈 글자: 날짜만 확인한다)
  final String timeText;

  const EventWindow({
    required this.title,
    required this.start,
    required this.end,
    this.timeText = '',
  });

  static const List<String> _weekdayNames = ['월', '화', '수', '목', '금', '토', '일'];

  static final RegExp _range = RegExp(
    r'(\d{1,2})(?::(\d{2})|시)\s*[~\-–～]\s*(\d{1,2})(?::(\d{2})|시)',
  );
  static final RegExp _clock = RegExp(r'(\d{1,2}):(\d{2})');
  static final RegExp _closed = RegExp(
    r'([월화수목금토일])(?:요일)?\s*(?:은|는)?\s*(?:휴관|휴무|휴장|정기\s*휴무|쉽니다|쉼)',
  );

  /// 운영 시간대 (분). "19:00~23:00" → (1140, 1380). 자정을 넘기면 끝에 24시간을 더한다.
  List<(int, int)> get ranges {
    final result = <(int, int)>[];
    for (final m in _range.allMatches(timeText)) {
      if (!_valid(m[1]!, m[3]!)) continue;
      final open = int.parse(m[1]!) * 60 + int.parse(m[2] ?? '0');
      var close = int.parse(m[3]!) * 60 + int.parse(m[4] ?? '0');
      if (close <= open) close += 24 * 60;
      result.add((open, close));
    }
    return result;
  }

  /// 시작 시각만 적힌 공연 (분). 운영 시간대 안의 시각은 빼고, 시작이 이른 순.
  List<int> get showTimes {
    final inRanges = [for (final m in _range.allMatches(timeText)) (m.start, m.end)];
    final times = <int>{
      for (final m in _clock.allMatches(timeText))
        if (!inRanges.any((r) => m.start >= r.$1 && m.end <= r.$2) && _valid(m[1]!, '0'))
          int.parse(m[1]!) * 60 + int.parse(m[2]!),
    };
    return times.toList()..sort();
  }

  /// 쉬는 요일 (DateTime.weekday, 월=1). "월요일 휴관" → {1}
  Set<int> get closedWeekdays => {
        for (final m in _closed.allMatches(timeText)) _weekdayNames.indexOf(m[1]!) + 1,
      };

  /// 시각 숫자가 말이 되는지 (시작 0~24시, 끝은 다음 날 새벽까지 30시)
  static bool _valid(String h1, String h2) => int.parse(h1) <= 24 && int.parse(h2) <= 30;

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  String _md(DateTime d) => '${d.month}/${d.day}';

  String _hm(int minutes) {
    final m = minutes % (24 * 60);
    return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  }

  /// 이 날 행사가 열리는지 (기간 안이고 쉬는 요일이 아니면)
  bool openOn(DateTime date) {
    final d = _day(date);
    return !d.isBefore(_day(start)) && !d.isAfter(_day(end)) && !closedWeekdays.contains(d.weekday);
  }

  /// [from] 이후 처음 열리는 날 (없으면 null)
  DateTime? firstOpenDay(DateTime from) {
    var d = _day(from).isBefore(_day(start)) ? _day(start) : _day(from);
    while (!d.isAfter(_day(end))) {
      if (openOn(d)) return d;
      d = d.add(const Duration(days: 1));
    }
    return null;
  }

  /// 행사 기간·시간 한 줄 (예: "11/13 ~ 11/29 · 매일 19:00~23:00")
  String get summary {
    final period = _day(start) == _day(end) ? _md(start) : '${_md(start)} ~ ${_md(end)}';
    return timeText.isEmpty ? period : '$period · $timeText';
  }

  /// [date]의 [startTime]에 코스를 시작해도 되는지. 행사가 1번 장소라서 시작 시각이 곧 행사에 가는 시각이다.
  /// 괜찮으면 null, 안 되면 사용자에게 보여 줄 이유.
  /// - 운영 시간대가 있으면: 그 안에서 시작하고 30분 이상 남아야 한다.
  /// - 공연 시작 시각만 있으면: 공연 1시간 전 ~ 공연 시작 사이에 시작해야 한다.
  /// - 시간을 읽지 못하면 날짜만 확인한다.
  String? check(DateTime date, TimeOfDay startTime) {
    final d = _day(date);
    if (d.isBefore(_day(start))) return '이 행사는 ${_md(start)}부터 열려요';
    if (d.isAfter(_day(end))) return '이 행사는 ${_md(end)}에 끝나요';
    if (closedWeekdays.contains(d.weekday)) return '이 행사는 ${_weekdayNames[d.weekday - 1]}요일에 쉬어요';

    final at = startTime.hour * 60 + startTime.minute;
    final open = ranges;
    if (open.isNotEmpty) {
      final ok = open.any((r) => (at >= r.$1 && at <= r.$2 - 30) || (at + 24 * 60 >= r.$1 && at + 24 * 60 <= r.$2 - 30));
      if (!ok) {
        return '이 행사는 ${open.map((r) => '${_hm(r.$1)}~${_hm(r.$2)}').join(', ')}에 열려요. 그 사이에 시작해 주세요';
      }
      return null;
    }
    final shows = showTimes;
    if (shows.isNotEmpty && !shows.any((s) => s - at >= 0 && s - at <= 60)) {
      return '이 공연은 ${shows.map(_hm).join(', ')}에 시작해요. 공연 1시간 전부터 시작할 수 있어요';
    }
    return null;
  }
}

class CourseFlowData {
  final FlowMode mode;
  final List<FriendInfo> friends;

  /// 약속 날짜/시간 (흐름 첫 단계에서 선택)
  DateTime? date;
  TimeOfDay startTime = const TimeOfDay(hour: 18, minute: 0);
  int durationHours = 4;

  /// 이번 약속의 만날 장소 (홈 상단 기준 위치와 별개)
  SelectedLocation? meetingLocation;

  /// 탐색 탭에서 "이 장소로 코스 짜기"로 고른 가게. 이 가게가 1번 장소가 된다.
  /// (만날 장소를 다른 곳으로 바꾸면 쓰지 않는다. 다른 동네에서 고른 가게([StartPlace.away])는 그대로 1번)
  StartPlace? startPlace;

  /// 사용자가 첫 단계에서 고른 코스 구성 (식사·카페·활동·술집 중 최대 3곳, 누른 순서).
  /// 비어 있으면 AI가 식사·카페·활동 3곳을 정한다. (술집은 고른 경우에만 넣는다)
  final List<String> courseSlots = [];

  /// 카페 칸에서 찾을 종류: '동네'(개인 카페) / '프랜차이즈'. null이면 상관없음 (2026-12-03: 커피·디저트에서 바꿈)
  /// 2026-12-08: 약속 정보 화면이 아니라 취향 화면(자리 조건 카페 줄 옆)에서 고르고, 내 취향에도 저장한다.
  /// 모임은 각자 고른 것을 합친다 (GroupRecommendService.cafeKindFor)
  String? cafeKind;

  /// 장소 사이 최대 도보 시간(분): 10 / 15 / 20. 걷기만일 때 만나는 곳 화면에서 고른다 (혼자·모임 같음).
  int maxWalkMinutes = 20;

  /// 이동 방법 (2026-12-05 만나는 곳 화면에서 하나만 고름). docs/specs/transport_modes.md
  TransportMode transportMode = TransportMode.walk;

  /// 탈것(대중교통·택시·자차)일 때 '어디까지 갈까요?' — 만나는 곳에서 20분 / 30분 안
  ReachRange reachRange = ReachRange.within20;

  /// '걷는 거리가 먼 곳'을 피하는지
  bool get avoidLongWalk => avoidFactors.contains('걷는 거리가 먼 곳');

  /// 실제로 지킬 장소 사이 도보 시간(분).
  /// - 걷기만: 고른 시간(10·15·20분). '걷는 거리가 먼 곳'을 피하면 10분 이하
  /// - 탈것: 걸어서 15분(피하면 10분) 안이면 걷고, 그보다 먼 구간만 탈것으로 잇는다 ([TransportRules.walkLimit])
  /// - 다른 동네 가게까지만 탈것([ridesToStart]): 가게부터는 걷기만처럼 고른 시간 안에서 걷는다
  int get walkLimit {
    if (transportMode.usesRide && !ridesToStart) return TransportRules.walkLimit(avoidLongWalk: avoidLongWalk);
    return avoidLongWalk && maxWalkMinutes > 10 ? 10 : maxWalkMinutes;
  }

  /// 다른 동네에서 고른 가게([StartPlace.away])가 만나는 곳에서 걸어서 몇 분인지 (직선 어림). 그런 가게가 없으면 null
  int? get walkToAwayStart {
    final start = startPlace;
    final meeting = meetingLocation;
    if (start == null || !start.away || start.isEvent || meeting == null) return null;
    return TransportRules.walkMinutesFor(TransportRules.straightMeters(meeting.x, meeting.y, start.x, start.y));
  }

  /// 다른 동네 가게가 걸어가기엔 멀어서 탈것이 꼭 필요한지 (만나는 곳 화면이 '걷기만'을 막는다)
  bool get awayStartNeedsRide => (walkToAwayStart ?? 0) > TransportRules.walkToStartMaxMinutes;

  /// 만나는 곳 → 다른 동네 가게(1번)를 탈것으로 가는지 (2026-12-09 시안 '이어지는 화면').
  /// 이때 탈것은 이 한 번뿐이고(한 코스에 한 번, [TransportRules.maxRidesPerCourse]),
  /// 가게부터는 걷기만처럼 고른 걷는 시간([maxWalkMinutes]) 안에서 걸어서 잇는다.
  bool get ridesToStart => transportMode.usesRide && awayStartNeedsRide;

  /// 술집 칸을 골랐는지 (그러면 '술자리' 피하기와 함께 고를 수 없다)
  bool get wantsBar => courseSlots.contains('술집');

  final List<String> withWhom = [];
  String? situation;

  /// '누구와'·'상황' 화면의 입력칸에 직접 적은 말 (예: "동호회 사람들", "부모님 생신"). 없으면 빈 글자.
  /// 모임은 방장이 '기타' 상황을 고르고 적은 말이 [situationNote]에 들어간다.
  String withWhomNote = '';
  String situationNote = '';

  /// AI에게 보여 줄 '누구와'. 직접 적은 말이 있으면 '기타' 대신 그 말을 쓴다.
  /// 예: [친구, 기타] + "동호회 사람들" → [친구, 동호회 사람들]
  List<String> get withWhomLabels {
    final note = withWhomNote.trim();
    return [
      for (final w in withWhom)
        if (note.isEmpty || w != '기타') w,
      if (note.isNotEmpty) note,
    ];
  }

  /// AI에게 보여 줄 '상황'. '기타'면 직접 적은 말, 다른 상황에 덧붙였으면 괄호로.
  /// 예: 기타 + "부모님 생신" → "부모님 생신", 데이트 + "첫 데이트" → "데이트 (첫 데이트)"
  String? get situationLabel {
    final note = situationNote.trim();
    if (note.isEmpty) return situation;
    if (situation == null || situation == '기타') return note;
    return '$situation ($note)';
  }

  /// 반려동물과 함께인지 (식사·카페·술집은 카카오에서 '애견동반'으로 나오는 곳을 먼저 찾는다)
  bool get withPet => withWhom.contains('반려동물과');

  final List<String> foodTypes = [];

  /// 먹기 싫은 음식 (모임 메모에서 AI가 읽은 것, 예: "고기 말고" → 고기). 식사 칸에서 그 음식점은 뺀다.
  final List<String> dislikedFoods = [];

  /// 칸별 자리 조건 (2026-12-03 설문 바꾸기 3단계: 모든 칸 공통 '분위기' 하나 대신).
  /// 칸 조건은 '칸:조건'(예: '식사:단체석', 칸마다 하나), 공통 조건은 이름 그대로('주차'). [PlaceConditions]
  /// 엔진·AI는 누구와에 맞지 않는 조건을 뺀 [activeConditions]를 쓴다.
  final List<String> conditions = [];

  /// 이번 코스에 쓰는 자리 조건: 혼자면 단체석은 뺀다 ([PlaceConditions.forCompanions], 2026-12-07).
  /// [conditions]는 그대로 둔다 (내 취향에 저장한 값을 잃지 않게)
  List<String> get activeConditions => PlaceConditions.forCompanions(conditions, withWhom);

  /// 모임에서 칸 조건을 칸마다 하나로 합치면서 빠진 다른 사람의 칸 조건 ('칸:조건', 2026-12-07 바뀐 설문 반영 확인 G1·G2).
  /// 예: 술집 조용한 바(준호) + 왁자지껄(서연)이면 [conditions]는 조용한 바, 여기는 왁자지껄.
  /// 후보를 더 찾고 후기로 확인하는 데만 쓴다 (AI 기획·고르기 규칙은 [conditions]만 본다). 혼자 코스는 늘 비어 있다.
  final List<String> otherConditions = [];

  /// 하고 싶은 활동 (전시, 쇼핑 등. 고르지 않아도 된다)
  final List<String> activities = [];
  final List<String> priorities = [];
  String? budget;
  final List<String> avoidFactors = [];

  /// 알레르기 · 못 먹는 음식
  final List<String> dietaryRestrictions = [];
  String dietaryNote = '';

  /// 못 먹는 음식 중 '조금도 안 돼요(알레르기)'인 것 (2026-12-07 바뀐 설문 반영 확인 8절).
  /// 이 음식은 주메뉴인 가게뿐 아니라 그 재료를 많이 쓰는 업종(밀가루 → 분식·중식·디저트 등)까지 뺀다
  /// ([CourseApiService.dietaryAllergyConflict]). '주메뉴만 피하면 돼요'(기본)면 비어 있고 지금처럼 주메뉴인 가게만 뺀다.
  /// 혼자: 설문에서 '조금도 안 돼요'를 고르면 고른 못 먹는 음식 전부. 모임: '조금도 안 돼요'라고 한 사람들의 못 먹는 음식 합집합.
  final List<String> strictDietary = [];

  /// 못 먹는 음식을 '조금도 안 돼요(알레르기)'로 피하는지 (혼자 설문의 답)
  bool get dietaryStrict => strictDietary.isNotEmpty;

  /// 약속 시간 날씨 (2026-12-07, docs/specs/weather.md). 코스를 짜기 전에 CourseApiService.prepareWeather가 채운다.
  /// 비·눈·미세먼지 나쁨·아주 추움/더움이면([CourseWeather.avoidOutdoor]) 활동 칸은 실내에서 찾고 한강공원으로 바꾸지 않는다.
  /// 예보를 못 받았거나 16일보다 먼 약속이면 null (날씨 없이 지금처럼 짠다).
  CourseWeather? weather;

  /// [weather]를 받은 약속 (만나는 곳·날짜·시각, WeatherService.keyOf). 날짜·장소가 바뀌면 다시 받는다.
  String? weatherFor;

  /// 저장된 '내 취향'을 이번 흐름에 채워 넣는다.
  void applyPreferences(UserPreferences prefs) {
    foodTypes
      ..clear()
      ..addAll(prefs.foodTypes);
    conditions
      ..clear()
      ..addAll(prefs.conditions);
    cafeKind = prefs.cafeKind;
    activities
      ..clear()
      ..addAll(prefs.activities);
    priorities
      ..clear()
      ..addAll(prefs.priorities);
    budget = prefs.budget;
    // 이번 약속에 술집 칸을 골랐으면 저장된 '술자리' 피하기는 이번에만 빼고 쓴다.
    avoidFactors
      ..clear()
      ..addAll(prefs.avoidFactors.where((f) => !(wantsBar && f == '술자리')));
    dietaryRestrictions
      ..clear()
      ..addAll(prefs.dietaryRestrictions);
    dietaryNote = prefs.dietaryNote;
    strictDietary
      ..clear()
      ..addAll(prefs.dietaryStrict ? prefs.dietaryRestrictions : const <String>[]);
  }

  UserPreferences toPreferences() => UserPreferences(
        foodTypes: List.of(foodTypes),
        conditions: List.of(conditions),
        cafeKind: cafeKind,
        activities: List.of(activities),
        priorities: List.of(priorities),
        budget: budget,
        avoidFactors: List.of(avoidFactors),
        dietaryRestrictions: List.of(dietaryRestrictions),
        dietaryNote: dietaryNote,
        dietaryStrict: dietaryStrict,
      );

  CourseFlowData({required this.mode, List<FriendInfo>? friends})
      : friends = friends ?? [];

  /// 시작 시간 기준 식사 종류 (기존 '점심 식사/저녁 식사/브런치' 상황을 대체)
  String get mealTime {
    if (startTime.hour < 11) return '브런치';
    if (startTime.hour < 16) return '점심';
    return '저녁';
  }

  /// 대표 이름들 (추천 코스 헤더에 사용)
  String get namesLabel {
    if (mode == FlowMode.solo) return '나';
    final others = friends.where((f) => !f.isMe).map((f) => f.name).toList();
    return [...others, '나'].join(', ');
  }
}

/// 사용자가 저장해 두는 '내 취향' (Firestore users/{uid}.preferences)
/// 약속마다 바뀌는 날짜·장소·누구와·상황은 포함하지 않는다.
class UserPreferences {
  final List<String> foodTypes;

  /// 칸별 자리 조건 ([PlaceConditions] 저장 값)
  final List<String> conditions;

  /// 카페 종류: '동네' / '프랜차이즈', null이면 상관없음 (2026-12-08 약속 정보 화면에서 취향으로 옮김, [CourseFlowData.cafeKind])
  final String? cafeKind;
  final List<String> activities;
  final List<String> priorities;
  final String? budget;
  final List<String> avoidFactors;
  final List<String> dietaryRestrictions;
  final String dietaryNote;

  /// 못 먹는 음식을 '조금도 안 돼요(알레르기)'로 피하는지. false면 '주메뉴만 피하면 돼요' (2026-12-07, 예전 취향은 false)
  final bool dietaryStrict;

  const UserPreferences({
    this.foodTypes = const [],
    this.conditions = const [],
    this.cafeKind,
    this.activities = const [],
    this.priorities = const [],
    this.budget,
    this.avoidFactors = const [],
    this.dietaryRestrictions = const [],
    this.dietaryNote = '',
    this.dietaryStrict = false,
  });

  /// 지금 설문 모양 번호. 2 = 2026-12-03 설문 바꾸기 (칸별 자리 조건, 활동 세분화, 예산 1~2만원부터, 피할 것 3개).
  /// 마이페이지 '내 취향'(users/{uid}.preferences)에 같이 저장한다 (PreferenceService.save).
  static const int currentVersion = 2;

  /// 저장된 취향이 지금 설문으로 고른 것인지 (users/{uid}.preferences 그대로).
  /// 예전 설문(분위기, '게임·오락' 같은 활동)으로 고른 취향이면 false → 가입 마무리처럼 새 설문으로 한 번 다시 고르게 한다
  /// (sign_up_flow.dart, 2026-12-03). 번호를 저장하기 전에 새 설문으로 저장한 취향은 자리 조건 칸('conditions')이 있어서 알아본다.
  static bool isCurrentMap(Map<String, dynamic> map) {
    final version = map['version'];
    if (version is num && version >= currentVersion) return true;
    return map.containsKey('conditions');
  }

  Map<String, dynamic> toMap() => {
        'foodTypes': foodTypes,
        'conditions': conditions,
        'cafeKind': cafeKind,
        'activities': activities,
        'priorities': priorities,
        'budget': budget,
        'avoidFactors': avoidFactors,
        'dietaryRestrictions': dietaryRestrictions,
        'dietaryNote': dietaryNote,
        'dietaryStrict': dietaryStrict,
      };

  factory UserPreferences.fromMap(Map<String, dynamic> map) {
    List<String> list(String key) => (map[key] as List<dynamic>? ?? [])
        .map((value) => value.toString())
        .toList();

    return UserPreferences(
      // 예전 선택지 '퓨전'은 '아시아'로 바뀌었고, '디저트'는 빠졌다. (디저트는 코스의 카페 칸에서 찾는다)
      // 2026-12-08 음식 1·2·3순위 + 세부 종류: 같은 갈래끼리 순위대로 모으고 직접 적은 음식은 뒤로 ([FoodCatalog.normalize]).
      // 예전 답은 누른 순서를 순위로 본다 (설문 번호는 올리지 않는다: 다시 고르라고 하지 않는다)
      foodTypes: FoodCatalog.normalize(list('foodTypes')),
      // 2026-12-03 설문 바꾸기 3단계: '분위기'(moods)는 없앴다. 예전 값은 읽지 않는다 (칸별 조건과 뜻이 달라서 옮기지 않는다).
      // 칸별 조건은 아는 값만, 칸마다 하나만 ('기존 내 취향으로 추천받기'처럼 설문 화면을 거치지 않을 때도 맞게)
      conditions: PlaceConditions.sanitize(list('conditions')),
      // 아는 값('동네'·'프랜차이즈')만. 예전 취향·모임 답에는 없다 (상관없음)
      cafeKind: SurveyValues.cafeKind(map['cafeKind']?.toString()),
      // 2026-12-03 설문 바꾸기: '공연·영화' → '영화', 예산 '~1만원' → '1~2만원', 겹치는 피할 요소 셋 정리
      activities: SurveyValues.activities(list('activities')),
      priorities: list('priorities'),
      budget: SurveyValues.budget(map['budget']?.toString()),
      avoidFactors: SurveyValues.avoidFactors(list('avoidFactors')),
      dietaryRestrictions: list('dietaryRestrictions'),
      dietaryNote: map['dietaryNote']?.toString() ?? '',
      dietaryStrict: map['dietaryStrict'] == true,
    );
  }

  /// 취향 요약 줄 (분기 화면, 마이페이지에서 사용)
  /// 예: ["한식·일식 · 식사 단체석, 주차 · 가성비 · 1~2만원", "🚫 갑각류, 웨이팅이 긴 곳"]
  List<String> get summaryLines {
    final likes = [
      if (foodTypes.isNotEmpty) FoodCatalog.describe(foodTypes, withRank: false, separator: '·'),
      if (conditions.isNotEmpty) PlaceConditions.describeShown(conditions),
      if (cafeKind != null) SurveyValues.cafeSlotLabel(cafeKind),
      if (activities.isNotEmpty) activities.join('·'),
      if (priorities.isNotEmpty) priorities.join('·'),
      if (budget != null) budget!,
    ].join(' · ');

    final avoids = [
      ...dietaryRestrictions,
      if (dietaryNote.trim().isNotEmpty) dietaryNote.trim(),
      ...avoidFactors,
    ];

    return [
      if (likes.isNotEmpty) likes,
      if (avoids.isNotEmpty) '🚫 ${avoids.join(', ')}',
    ];
  }
}

/// 코스를 구성하는 한 개의 장소(식사/카페/활동 등)
class CourseStop {
  final String category; // 식사 / 카페 / 활동
  final String timeRange; // 18:00 ~ 19:30
  final String name;
  final String info; // 한식 · 사직동 · 1km
  final IconData icon;
  final Color color;

  /// 장소 좌표 (WGS84). x = 경도(longitude), y = 위도(latitude)
  /// 더미 데이터처럼 좌표가 없는 장소는 null 입니다.
  final double? x;
  final double? y;

  /// 카카오맵 가게 화면 링크 (공유용, 없으면 빈 문자열)
  final String placeUrl;

  /// AI가 쓴 추천 이유 (AI가 고르지 않은 장소는 빈 문자열)
  final String reason;

  /// Google Places 정보 (목록·카드에만 보여 준다. 지도 위에는 표시하지 않는다)
  final String photoUrl;
  final double? rating;
  final int ratingCount;

  /// 추천할 때 확인한 Google 장소 id. 저장해 두면 다음부터 이름·위치로 다시 맞춰 보지 않고 바로 찾는다.
  /// (모르면 빈 문자열)
  final String googlePlaceId;

  /// 추천할 때 확인한 정보 한 줄 (예: "평점 4.5(120) · 보통 가격 · 최근 3개월 블로그 12개(협찬 제외)").
  /// 코스 카드에 "확인한 정보"로 보여 준다. 확인하지 않은 곳(직접 찾기 등)은 빈 문자열. 저장하지 않는다.
  final String verified;

  const CourseStop({
    required this.category,
    required this.timeRange,
    required this.name,
    required this.info,
    required this.icon,
    required this.color,
    this.x,
    this.y,
    this.placeUrl = '',
    this.reason = '',
    this.photoUrl = '',
    this.rating,
    this.ratingCount = 0,
    this.googlePlaceId = '',
    this.verified = '',
  });

  bool get hasCoordinate => x != null && y != null;

  /// 화면에 보여 줄 짧은 업종 이름. 카카오 분류 전체("음식점 > 카페 > 테마카페 > 디저트카페") 대신 마지막 단계만.
  String get kindLabel {
    final first = info.split('·').first.trim();
    final last = first.split('>').last.trim();
    return last.isEmpty ? category : last;
  }

  /// 추천 이유만 바꾼 복사본 (AI가 고르지 않은 장소에 이유를 붙일 때)
  CourseStop withReason(String reason) => CourseStop(
        category: category,
        timeRange: timeRange,
        name: name,
        info: info,
        icon: icon,
        color: color,
        x: x,
        y: y,
        placeUrl: placeUrl,
        reason: reason,
        photoUrl: photoUrl,
        rating: rating,
        ratingCount: ratingCount,
        googlePlaceId: googlePlaceId,
        verified: verified,
      );

  /// 사진만 바꾼 복사본 (행사 포스터처럼 Google 사진이 아닌 사진을 쓸 때)
  CourseStop withPhoto(String photoUrl) => CourseStop(
        category: category,
        timeRange: timeRange,
        name: name,
        info: info,
        icon: icon,
        color: color,
        x: x,
        y: y,
        placeUrl: placeUrl,
        reason: reason,
        photoUrl: photoUrl,
        rating: rating,
        ratingCount: ratingCount,
        googlePlaceId: googlePlaceId,
        verified: verified,
      );

  /// 시간대만 바꾼 복사본 (편집·저장 화면에서 시간을 다시 나눌 때)
  CourseStop withTimeRange(String timeRange) => CourseStop(
        category: category,
        timeRange: timeRange,
        name: name,
        info: info,
        icon: icon,
        color: color,
        x: x,
        y: y,
        placeUrl: placeUrl,
        reason: reason,
        photoUrl: photoUrl,
        rating: rating,
        ratingCount: ratingCount,
        googlePlaceId: googlePlaceId,
        verified: verified,
      );
}

/// 코스 상세 페이지에 쓰이는 추가 정보
class PlaceDetail {
  final String category;
  final double rating;
  final int reviewCount;
  final String description;
  final String hours;
  final String menu;
  final String priceRange;
  final String facility;
  final IconData icon;
  final Color color;

  const PlaceDetail({
    required this.category,
    required this.rating,
    required this.reviewCount,
    required this.description,
    required this.hours,
    required this.menu,
    required this.priceRange,
    required this.facility,
    required this.icon,
    required this.color,
  });
}

/// 하나의 추천 코스 (식사 → 카페 → 활동)
class RecommendedCourse {
  final String headerTitle;
  final List<CourseStop> stops;
  final String estimatedDuration;
  final PlaceDetail detail; // 코스 상세 보기에 쓰이는 대표 장소 상세정보
  final int detailStopIndex; // detail 이 어느 stop 에 대응하는지

  /// AI가 쓴 코스 한 줄 소개 (없으면 빈 문자열)
  final String summary;

  /// AI가 기획하거나 고른 코스인지. 아니면 'AI 맞춤 코스' 배지를 숨긴다.
  final bool aiGenerated;

  /// 추천하면서 생긴 안내 (예: "이 동네는 가게가 적어서 조금 멀리까지 찾았어요")
  final String notice;

  /// 지난번 아쉬웠다고 남겨서 이번 추천 후보에서 뺀 가게 이름 (다녀온 코스 기억하기, 결과 화면에 한 줄 안내)
  final List<String> skippedPlaces;

  const RecommendedCourse({
    required this.headerTitle,
    required this.stops,
    required this.estimatedDuration,
    required this.detail,
    this.detailStopIndex = 0,
    this.summary = '',
    this.aiGenerated = false,
    this.notice = '',
    this.skippedPlaces = const [],
  });
}