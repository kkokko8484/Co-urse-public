import 'package:flutter/material.dart';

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
  final List<String> moods;
  final List<String> priorities;
  final List<String> avoidFactors;

  /// 모임 코스면 모임 id (모두의 설문 답을 합쳐서 쓴다)
  final String? groupSessionId;

  const ReviewContext({
    this.withWhom = const [],
    this.situation,
    this.moods = const [],
    this.priorities = const [],
    this.avoidFactors = const [],
    this.groupSessionId,
  });

  factory ReviewContext.fromFlow(CourseFlowData data) => ReviewContext(
        withWhom: List.of(data.withWhom),
        situation: data.situation,
        moods: List.of(data.moods),
        priorities: List.of(data.priorities),
        avoidFactors: List.of(data.avoidFactors),
      );

  /// 캐시 구분용
  String get signature =>
      '$withWhom|$situation|$moods|$priorities|$avoidFactors|$groupSessionId';
}

/// "여기서 코스 만들기"로 고른 가게 (카카오 검색 결과 그대로)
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
  });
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

  /// 탐색 탭에서 "여기서 코스 만들기"로 고른 가게. 이 가게가 1번 장소가 된다.
  /// (만날 장소를 다른 곳으로 바꾸면 쓰지 않는다)
  StartPlace? startPlace;

  /// 사용자가 첫 단계에서 고른 코스 구성 (식사·카페·활동, 누른 순서).
  /// 비어 있으면 AI가 3곳을 정한다.
  final List<String> courseSlots = [];

  final List<String> withWhom = [];
  String? situation;
  final List<String> foodTypes = [];
  final List<String> moods = [];

  /// 하고 싶은 활동 (전시, 쇼핑 등. 고르지 않아도 된다)
  final List<String> activities = [];
  final List<String> priorities = [];
  String? budget;
  final List<String> avoidFactors = [];

  /// 알레르기 · 못 먹는 음식
  final List<String> dietaryRestrictions = [];
  String dietaryNote = '';

  /// 저장된 '내 취향'을 이번 흐름에 채워 넣는다.
  void applyPreferences(UserPreferences prefs) {
    foodTypes
      ..clear()
      ..addAll(prefs.foodTypes);
    moods
      ..clear()
      ..addAll(prefs.moods);
    activities
      ..clear()
      ..addAll(prefs.activities);
    priorities
      ..clear()
      ..addAll(prefs.priorities);
    budget = prefs.budget;
    avoidFactors
      ..clear()
      ..addAll(prefs.avoidFactors);
    dietaryRestrictions
      ..clear()
      ..addAll(prefs.dietaryRestrictions);
    dietaryNote = prefs.dietaryNote;
  }

  UserPreferences toPreferences() => UserPreferences(
        foodTypes: List.of(foodTypes),
        moods: List.of(moods),
        activities: List.of(activities),
        priorities: List.of(priorities),
        budget: budget,
        avoidFactors: List.of(avoidFactors),
        dietaryRestrictions: List.of(dietaryRestrictions),
        dietaryNote: dietaryNote,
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
  final List<String> moods;
  final List<String> activities;
  final List<String> priorities;
  final String? budget;
  final List<String> avoidFactors;
  final List<String> dietaryRestrictions;
  final String dietaryNote;

  const UserPreferences({
    this.foodTypes = const [],
    this.moods = const [],
    this.activities = const [],
    this.priorities = const [],
    this.budget,
    this.avoidFactors = const [],
    this.dietaryRestrictions = const [],
    this.dietaryNote = '',
  });

  Map<String, dynamic> toMap() => {
        'foodTypes': foodTypes,
        'moods': moods,
        'activities': activities,
        'priorities': priorities,
        'budget': budget,
        'avoidFactors': avoidFactors,
        'dietaryRestrictions': dietaryRestrictions,
        'dietaryNote': dietaryNote,
      };

  factory UserPreferences.fromMap(Map<String, dynamic> map) {
    List<String> list(String key) => (map[key] as List<dynamic>? ?? [])
        .map((value) => value.toString())
        .toList();

    return UserPreferences(
      // 예전 선택지 '퓨전'은 '아시아'로 바뀌었고, '디저트'는 빠졌다. (디저트는 코스의 카페 칸에서 찾는다)
      foodTypes: list('foodTypes')
          .where((f) => f != '디저트')
          .map((f) => f == '퓨전' ? '아시아' : f)
          .toSet()
          .toList(),
      moods: list('moods'),
      activities: list('activities'),
      priorities: list('priorities'),
      budget: map['budget']?.toString(),
      avoidFactors: list('avoidFactors'),
      dietaryRestrictions: list('dietaryRestrictions'),
      dietaryNote: map['dietaryNote']?.toString() ?? '',
    );
  }

  /// 취향 요약 줄 (분기 화면, 마이페이지에서 사용)
  /// 예: ["한식·일식 · 조용한 · 가성비 · 1~2만원", "🚫 갑각류, 웨이팅이 긴 곳"]
  List<String> get summaryLines {
    final likes = [
      if (foodTypes.isNotEmpty) foodTypes.join('·'),
      if (moods.isNotEmpty) moods.join('·'),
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

  const RecommendedCourse({
    required this.headerTitle,
    required this.stops,
    required this.estimatedDuration,
    required this.detail,
    this.detailStopIndex = 0,
    this.summary = '',
    this.aiGenerated = false,
    this.notice = '',
  });
}