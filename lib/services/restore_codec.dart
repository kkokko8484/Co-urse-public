import 'package:flutter/material.dart';

import '../models/models.dart';
import '../models/transport.dart';
import '../widgets/schedule_save.dart' show ScheduleWhen;
import 'course_api_service.dart';
import 'kakao_local_service.dart';

/// 웹에서 마지막 화면을 되살릴 때(services/screen_restore.dart) 화면이 들고 있던 값을 브라우저 저장소에
/// 적을 수 있는 모양(JSON)으로 바꾸고 되돌린다 (2026-12-09).
/// 이상한 값은 기본값으로 읽는다. 되돌리지 못하면(필수 값이 없으면) null.
class RestoreCodec {
  RestoreCodec._();

  // ── 기본 값 ──

  static String _str(Object? v) => v is String ? v : (v == null ? '' : v.toString());
  static String? _strOrNull(Object? v) => v is String ? v : null;
  static double? _num(Object? v) => v is num ? v.toDouble() : null;
  static int _int(Object? v, [int fallback = 0]) => v is num ? v.toInt() : fallback;
  static bool _bool(Object? v) => v == true;
  static List<String> _strings(Object? v) => [if (v is List) for (final e in v) if (e != null) e.toString()];
  static Map<String, dynamic>? _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

  /// 날짜 (한국 벽시계 시각, utils/kst.dart) → [연, 월, 일]
  static List<int> _day(DateTime d) => [d.year, d.month, d.day];
  static DateTime? _dayFrom(Object? v) {
    if (v is! List || v.length < 3 || v.any((e) => e is! num)) return null;
    return DateTime((v[0] as num).toInt(), (v[1] as num).toInt(), (v[2] as num).toInt());
  }

  static List<int> _time(TimeOfDay t) => [t.hour, t.minute];
  static TimeOfDay? _timeFrom(Object? v) {
    if (v is! List || v.length < 2 || v.any((e) => e is! num)) return null;
    final h = (v[0] as num).toInt();
    final m = (v[1] as num).toInt();
    if (h < 0 || h > 23 || m < 0 || m > 59) return null;
    return TimeOfDay(hour: h, minute: m);
  }

  // ── 아이콘·색 ──

  /// 장소에 쓰는 아이콘들 (코스 칸 아이콘 CourseApiService.stopKinds, 탐색 탭 가게 아이콘 등).
  /// 아이콘은 글꼴 번호로만 저장하고 이 목록에서 같은 번호를 찾는다 (웹 빌드가 쓰지 않는 아이콘을 지우므로 새로 만들 수 없다).
  static const List<IconData> _icons = [
    Icons.restaurant,
    Icons.local_cafe,
    Icons.cake,
    Icons.park,
    Icons.local_bar,
    Icons.place,
    Icons.place_rounded,
    Icons.place_outlined,
    Icons.casino,
    Icons.restaurant_rounded,
    Icons.local_cafe_rounded,
    Icons.local_bar_outlined,
    Icons.eco_outlined,
    Icons.photo_camera_outlined,
    Icons.event,
    Icons.event_outlined,
    Icons.museum_outlined,
    Icons.theater_comedy_outlined,
    Icons.local_activity_outlined,
  ];

  /// 저장한 아이콘 번호 → 아이콘. 모르는 번호면 칸 아이콘(식사·카페·…), 그것도 없으면 장소 핀
  static IconData iconOf(Object? code, String category) {
    if (code is num) {
      for (final icon in _icons) {
        if (icon.codePoint == code.toInt()) return icon;
      }
    }
    return CourseApiService.stopKinds[category]?.$2 ??
        CourseApiService.stopKinds[CourseApiService.slotOf(category)]?.$2 ??
        Icons.place;
  }

  static Color _colorOf(Object? v, String category) {
    if (v is num) return Color(v.toInt());
    return CourseApiService.stopKinds[category]?.$3 ??
        CourseApiService.stopKinds[CourseApiService.slotOf(category)]?.$3 ??
        const Color(0xFFE8734A);
  }

  // ── 장소 ──

  static Map<String, dynamic> stop(CourseStop s) => {
        'category': s.category,
        'timeRange': s.timeRange,
        'name': s.name,
        'info': s.info,
        'icon': s.icon.codePoint,
        'color': s.color.toARGB32(),
        if (s.x != null) 'x': s.x,
        if (s.y != null) 'y': s.y,
        if (s.placeUrl.isNotEmpty) 'placeUrl': s.placeUrl,
        if (s.reason.isNotEmpty) 'reason': s.reason,
        if (s.photoUrl.isNotEmpty) 'photoUrl': s.photoUrl,
        if (s.rating != null) 'rating': s.rating,
        if (s.ratingCount != 0) 'ratingCount': s.ratingCount,
        if (s.googlePlaceId.isNotEmpty) 'googlePlaceId': s.googlePlaceId,
        if (s.verified.isNotEmpty) 'verified': s.verified,
      };

  static CourseStop? stopFrom(Object? raw) {
    final m = _map(raw);
    if (m == null) return null;
    final name = _str(m['name']);
    if (name.isEmpty) return null;
    final category = _str(m['category']);
    return CourseStop(
      category: category,
      timeRange: _str(m['timeRange']),
      name: name,
      info: _str(m['info']),
      icon: iconOf(m['icon'], category),
      color: _colorOf(m['color'], category),
      x: _num(m['x']),
      y: _num(m['y']),
      placeUrl: _str(m['placeUrl']),
      reason: _str(m['reason']),
      photoUrl: _str(m['photoUrl']),
      rating: _num(m['rating']),
      ratingCount: _int(m['ratingCount']),
      googlePlaceId: _str(m['googlePlaceId']),
      verified: _str(m['verified']),
    );
  }

  static Map<String, dynamic> _detail(PlaceDetail d) => {
        'category': d.category,
        'rating': d.rating,
        'reviewCount': d.reviewCount,
        'description': d.description,
        'hours': d.hours,
        'menu': d.menu,
        'priceRange': d.priceRange,
        'facility': d.facility,
        'icon': d.icon.codePoint,
        'color': d.color.toARGB32(),
      };

  static PlaceDetail _detailFrom(Object? raw) {
    final m = _map(raw) ?? const <String, dynamic>{};
    final category = _str(m['category']);
    return PlaceDetail(
      category: category,
      rating: _num(m['rating']) ?? 0,
      reviewCount: _int(m['reviewCount']),
      description: _str(m['description']),
      hours: _str(m['hours']),
      menu: _str(m['menu']),
      priceRange: _str(m['priceRange']),
      facility: _str(m['facility']),
      icon: iconOf(m['icon'], category),
      color: _colorOf(m['color'], category),
    );
  }

  // ── 코스 ──

  static Map<String, dynamic> course(RecommendedCourse c) => {
        'title': c.headerTitle,
        'stops': [for (final s in c.stops) stop(s)],
        'duration': c.estimatedDuration,
        'detail': _detail(c.detail),
        'detailIndex': c.detailStopIndex,
        if (c.summary.isNotEmpty) 'summary': c.summary,
        if (c.aiGenerated) 'ai': true,
        if (c.notice.isNotEmpty) 'notice': c.notice,
        if (c.skippedPlaces.isNotEmpty) 'skipped': c.skippedPlaces,
      };

  static RecommendedCourse? courseFrom(Object? raw) {
    final m = _map(raw);
    if (m == null) return null;
    final stops = [
      if (m['stops'] is List)
        for (final s in m['stops'] as List)
          if (stopFrom(s) case final stop?) stop,
    ];
    if (stops.isEmpty) return null;
    return RecommendedCourse(
      headerTitle: _str(m['title']),
      stops: stops,
      estimatedDuration: _str(m['duration']),
      detail: _detailFrom(m['detail']),
      detailStopIndex: _int(m['detailIndex']),
      summary: _str(m['summary']),
      aiGenerated: _bool(m['ai']),
      notice: _str(m['notice']),
      skippedPlaces: _strings(m['skipped']),
    );
  }

  // ── 약속 정보 (설문 답) ──

  /// 코스 문서에도 같은 모양으로 남긴다 (다른 동네 가게, FirestoreService.saveCourse)
  static Map<String, dynamic> startPlaceMap(StartPlace p) => _startPlace(p);
  static StartPlace? startPlaceFromMap(Object? raw) => _startPlaceFrom(raw);

  static Map<String, dynamic> _startPlace(StartPlace p) => {
        'id': p.id,
        'name': p.name,
        'categoryName': p.categoryName,
        'categoryGroupCode': p.categoryGroupCode,
        'addressName': p.addressName,
        'roadAddressName': p.roadAddressName,
        'phone': p.phone,
        'placeUrl': p.placeUrl,
        'x': p.x,
        'y': p.y,
        if (p.eventWindow case final w?)
          'event': {'title': w.title, 'start': _day(w.start), 'end': _day(w.end), 'timeText': w.timeText},
        if (p.imageUrl.isNotEmpty) 'imageUrl': p.imageUrl,
        if (p.note.isNotEmpty) 'note': p.note,
        if (p.away) 'away': true,
      };

  static StartPlace? _startPlaceFrom(Object? raw) {
    final m = _map(raw);
    if (m == null) return null;
    final x = _num(m['x']);
    final y = _num(m['y']);
    if (x == null || y == null || _str(m['name']).isEmpty) return null;
    EventWindow? window;
    final e = _map(m['event']);
    if (e != null) {
      final start = _dayFrom(e['start']);
      final end = _dayFrom(e['end']);
      if (start != null && end != null) {
        window = EventWindow(title: _str(e['title']), start: start, end: end, timeText: _str(e['timeText']));
      }
    }
    return StartPlace(
      id: _str(m['id']),
      name: _str(m['name']),
      categoryName: _str(m['categoryName']),
      categoryGroupCode: _str(m['categoryGroupCode']),
      addressName: _str(m['addressName']),
      roadAddressName: _str(m['roadAddressName']),
      phone: _str(m['phone']),
      placeUrl: _str(m['placeUrl']),
      x: x,
      y: y,
      eventWindow: window,
      imageUrl: _str(m['imageUrl']),
      note: _str(m['note']),
      away: m['away'] == true,
    );
  }

  /// 코스 흐름에서 고른 값 전부. 날씨([CourseFlowData.weather])는 담지 않는다 (필요하면 다시 받는다)
  static Map<String, dynamic> flow(CourseFlowData d) => {
        'mode': d.mode.name,
        if (d.friends.isNotEmpty) 'friends': [for (final f in d.friends) {'name': f.name, 'isMe': f.isMe}],
        if (d.date case final date?) 'date': _day(date),
        'start': _time(d.startTime),
        'hours': d.durationHours,
        if (d.meetingLocation case final l?) 'meeting': l.toMap(),
        if (d.startPlace case final p?) 'startPlace': _startPlace(p),
        'slots': d.courseSlots,
        if (d.cafeKind != null) 'cafeKind': d.cafeKind,
        'maxWalk': d.maxWalkMinutes,
        'transport': d.transportMode.name,
        'reach': d.reachRange.minutes,
        'withWhom': d.withWhom,
        if (d.situation != null) 'situation': d.situation,
        if (d.withWhomNote.isNotEmpty) 'withWhomNote': d.withWhomNote,
        if (d.situationNote.isNotEmpty) 'situationNote': d.situationNote,
        'foodTypes': d.foodTypes,
        if (d.dislikedFoods.isNotEmpty) 'dislikedFoods': d.dislikedFoods,
        'conditions': d.conditions,
        if (d.otherConditions.isNotEmpty) 'otherConditions': d.otherConditions,
        'activities': d.activities,
        'priorities': d.priorities,
        if (d.budget != null) 'budget': d.budget,
        'avoidFactors': d.avoidFactors,
        'dietaryRestrictions': d.dietaryRestrictions,
        if (d.dietaryNote.isNotEmpty) 'dietaryNote': d.dietaryNote,
        if (d.strictDietary.isNotEmpty) 'strictDietary': d.strictDietary,
      };

  static CourseFlowData? flowFrom(Object? raw) {
    final m = _map(raw);
    if (m == null) return null;
    final mode = FlowMode.values.firstWhere((v) => v.name == m['mode'], orElse: () => FlowMode.solo);
    final friends = [
      if (m['friends'] is List)
        for (final f in m['friends'] as List)
          if (_map(f) case final f?) FriendInfo(_str(f['name']), isMe: _bool(f['isMe'])),
    ];
    final data = CourseFlowData(mode: mode, friends: friends)
      ..date = _dayFrom(m['date'])
      ..startTime = _timeFrom(m['start']) ?? const TimeOfDay(hour: 18, minute: 0)
      ..durationHours = _int(m['hours'], 4).clamp(1, 24)
      ..meetingLocation = _map(m['meeting']) == null ? null : SelectedLocation.fromMap(_map(m['meeting'])!)
      ..startPlace = _startPlaceFrom(m['startPlace'])
      ..cafeKind = _strOrNull(m['cafeKind'])
      ..maxWalkMinutes = _int(m['maxWalk'], 20)
      ..transportMode = TransportMode.fromName(_strOrNull(m['transport']))
      ..reachRange = ReachRange.fromMinutes(_num(m['reach'])?.toInt())
      ..situation = _strOrNull(m['situation'])
      ..withWhomNote = _str(m['withWhomNote'])
      ..situationNote = _str(m['situationNote'])
      ..budget = _strOrNull(m['budget'])
      ..dietaryNote = _str(m['dietaryNote']);
    data.courseSlots.addAll(_strings(m['slots']));
    data.withWhom.addAll(_strings(m['withWhom']));
    data.foodTypes.addAll(_strings(m['foodTypes']));
    data.dislikedFoods.addAll(_strings(m['dislikedFoods']));
    data.conditions.addAll(_strings(m['conditions']));
    data.otherConditions.addAll(_strings(m['otherConditions']));
    data.activities.addAll(_strings(m['activities']));
    data.priorities.addAll(_strings(m['priorities']));
    data.avoidFactors.addAll(_strings(m['avoidFactors']));
    data.dietaryRestrictions.addAll(_strings(m['dietaryRestrictions']));
    data.strictDietary.addAll(_strings(m['strictDietary']));
    return data;
  }

  // ── 날짜·시각 (결과 화면 위 요약 카드) ──

  static Map<String, dynamic> when(ScheduleWhen w) => {
        'date': _day(w.date),
        'start': _time(w.startTime),
        'hours': w.durationHours,
        if (w.durationMinutes != null) 'minutes': w.durationMinutes,
      };

  static ScheduleWhen? whenFrom(Object? raw) {
    final m = _map(raw);
    if (m == null) return null;
    final date = _dayFrom(m['date']);
    final start = _timeFrom(m['start']);
    if (date == null || start == null) return null;
    return ScheduleWhen(
      date: date,
      startTime: start,
      durationHours: _int(m['hours'], 4),
      durationMinutes: _num(m['minutes'])?.toInt(),
    );
  }

  // ── 후기 요약 기준·카카오 가게 ──

  static Map<String, dynamic> review(ReviewContext r) => {
        if (r.withWhom.isNotEmpty) 'withWhom': r.withWhom,
        if (r.situation != null) 'situation': r.situation,
        if (r.conditions.isNotEmpty) 'conditions': r.conditions,
        if (r.priorities.isNotEmpty) 'priorities': r.priorities,
        if (r.avoidFactors.isNotEmpty) 'avoidFactors': r.avoidFactors,
        if (r.groupSessionId != null) 'group': r.groupSessionId,
      };

  static ReviewContext reviewFrom(Object? raw) {
    final m = _map(raw);
    if (m == null) return const ReviewContext();
    return ReviewContext(
      withWhom: _strings(m['withWhom']),
      situation: _strOrNull(m['situation']),
      conditions: _strings(m['conditions']),
      priorities: _strings(m['priorities']),
      avoidFactors: _strings(m['avoidFactors']),
      groupSessionId: _strOrNull(m['group']),
    );
  }

  /// 카카오 검색 결과와 같은 모양으로 적어서 [KakaoPlace.fromJson]으로 되돌린다
  static Map<String, dynamic> kakao(KakaoPlace p) => {
        'id': p.id,
        'place_name': p.name,
        'category_name': p.categoryName,
        'address_name': p.addressName,
        'road_address_name': p.roadAddressName,
        'phone': p.phone,
        'place_url': p.placeUrl,
        'x': p.x.toString(),
        'y': p.y.toString(),
        'distance': p.distance.toString(),
        'category_group_code': p.categoryGroupCode,
      };

  static KakaoPlace? kakaoFrom(Object? raw) {
    final m = _map(raw);
    if (m == null || _str(m['place_name']).isEmpty) return null;
    return KakaoPlace.fromJson(m);
  }
}
