import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart' show TimeOfDay;

import '../models/models.dart';
import '../utils/kst.dart';

/// 홈 '이번 주 근처 행사' (docs/specs/home_events.md)
/// 서버 함수(functions/events.js)가 매일 새벽 공공데이터(서울문화포털·한국관광공사)에서 이번 주 행사를 모아
/// `nearby_events/{지도 칸}`에 저장해 둔다. 앱은 홈 위치 주변 3×3칸만 읽고, 거리·날짜로 다시 거른다.
/// (API 키는 서버에만 있다. 앱은 공공데이터 API를 직접 부르지 않는다)

/// 행사 하나 (서버가 저장한 모양 그대로 + 홈 위치에서의 거리)
class NearbyEvent {
  final String id;

  /// 'seoul'(서울문화포털) 또는 'tour'(한국관광공사)
  final String source;
  final String title;

  /// 전시 / 공연 / 축제 / 행사 / 영화 / 공연·행사
  final String kind;

  /// 장소 이름 (서울 행사만. 관광공사 행사는 비어 있다)
  final String place;
  final String address;

  /// 짧은 지역 (예: "서울 종로구")
  final String area;

  /// 한국 날짜 (시각 없이)
  final DateTime start;
  final DateTime end;

  /// 공연 시간 안내 (예: "금요일 19:30, 토·일요일 15:00")
  final String time;

  /// 요금 안내 (무료면 "무료")
  final String fee;
  final bool? isFree;
  final String imageUrl;

  /// 상세 페이지 (없으면 빈 글자)
  final String link;
  final double lat;
  final double lng;

  /// 홈 위치에서 직선거리
  final int distanceMeters;

  const NearbyEvent({
    required this.id,
    required this.source,
    required this.title,
    required this.kind,
    required this.place,
    required this.address,
    required this.area,
    required this.start,
    required this.end,
    required this.time,
    required this.fee,
    required this.isFree,
    required this.imageUrl,
    required this.link,
    required this.lat,
    required this.lng,
    this.distanceMeters = 0,
  });

  /// 서버가 저장한 항목 하나. 필수 값(제목·날짜·좌표)이 없으면 null.
  static NearbyEvent? fromMap(Map<String, dynamic> map, {int distanceMeters = 0}) {
    final start = _date(map['start']);
    final end = _date(map['end']) ?? start;
    final lat = (map['lat'] as num?)?.toDouble();
    final lng = (map['lng'] as num?)?.toDouble();
    final title = map['title']?.toString().trim() ?? '';
    if (start == null || end == null || lat == null || lng == null || title.isEmpty) return null;

    String s(String key) => map[key]?.toString().trim() ?? '';
    return NearbyEvent(
      id: s('id'),
      source: s('src'),
      title: title,
      kind: s('kind').isEmpty ? '행사' : s('kind'),
      place: s('place'),
      address: s('addr'),
      area: s('area'),
      start: start,
      end: end,
      time: s('time'),
      fee: s('fee'),
      isFree: map['free'] is bool ? map['free'] as bool : null,
      imageUrl: s('img'),
      link: s('link'),
      lat: lat,
      lng: lng,
      distanceMeters: distanceMeters,
    );
  }

  static DateTime? _date(Object? value) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(value?.toString() ?? '');
    if (m == null) return null;
    return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  }

  /// 카드·목록에 쓰는 장소 (장소 이름이 없으면 지역)
  String get placeLabel => place.isNotEmpty ? place : area;

  /// 출처 표시 (공공누리: 출처를 밝혀야 한다. 서울 열린데이터광장 약관 제10조: "서울특별시 공공데이터" 명시)
  String get sourceLabel => source == 'seoul' ? '서울특별시 공공데이터 (서울문화포털)' : '한국관광공사';

  /// 목록 아래 한 줄 출처 (두 출처 모두)
  static const String attribution = '행사 정보: 서울특별시 공공데이터 · 한국관광공사';

  /// 코스를 짤 때 만나는 곳으로 쓸 위치
  SelectedLocation get location => SelectedLocation(
        displayName: place.isNotEmpty ? place : title,
        address: address.isNotEmpty ? address : area,
        x: lng,
        y: lat,
      );

  String get distanceLabel => distanceMeters < 1000
      ? '${(distanceMeters / 10).round() * 10}m'
      : '${(distanceMeters / 1000).toStringAsFixed(1)}km';

  static const List<String> _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  String _md(DateTime d, DateTime today) =>
      d.year == today.year ? '${d.month}/${d.day}' : '${d.year}.${d.month}.${d.day}';

  /// 기간 글자: 하루면 "11/26 (목)", 이미 시작했으면 "~ 11/30", 아니면 "11/22 ~ 11/30"
  String periodLabel(DateTime today) {
    if (_sameDay(start, end)) return '${_md(start, today)} (${_weekdays[start.weekday - 1]})';
    if (!start.isAfter(today)) return '~ ${_md(end, today)}';
    return '${_md(start, today)} ~ ${_md(end, today)}';
  }

  /// 오늘 열리는지
  bool isOnNow(DateTime today) => !start.isAfter(today) && !end.isBefore(today);

  /// "진행 중" / "11/22 시작"
  String statusLabel(DateTime today) =>
      isOnNow(today) ? '진행 중' : '${start.month}/${start.day} 시작';

  /// 코스를 짤 날: 진행 중이면 오늘, 아니면 시작하는 날
  DateTime courseDate(DateTime today) => start.isAfter(today) ? start : today;

  /// 시간 안내에 처음 나오는 시각 (예: "매일 19:00~23:00" → 19:00, "금요일 19:30, 토·일요일 15:00" → 19:30).
  /// 코스를 그 시각에 시작해서 1번(행사)이 행사 시간에 맞게. 없거나 9~21시 밖이면 null (흐름 기본 시각을 쓴다).
  TimeOfDay? get startTimeHint {
    final m = RegExp(r'([01]?\d|2[0-3])\s*[:시]\s*([0-5]\d)').firstMatch(time);
    if (m == null) return null;
    final hour = int.parse(m[1]!);
    if (hour < 9 || hour > 21) return null;
    return TimeOfDay(hour: hour, minute: int.parse(m[2]!));
  }

  /// 코스의 1번 장소로 넣을 때 (홈 행사 → [여기서 코스 만들기]). 칸은 '활동',
  /// 업종 글자는 행사 종류(전시·공연…), 사진은 포스터, 설명은 "이번 주 전시 · 매일 19:00~23:00".
  StartPlace toStartPlace(DateTime today) => StartPlace(
        id: id.isEmpty ? 'event_$title' : id,
        name: title,
        // 마지막 '>' 뒤가 화면의 업종 글자가 된다. 업종 글자의 '·'는 줄 구분으로 읽혀서 '/'로 바꾼다.
        categoryName: '문화,예술 > ${kind.replaceAll('·', '/')}',
        categoryGroupCode: 'CT1',
        addressName: address.isNotEmpty ? address : area,
        roadAddressName: place,
        phone: '',
        placeUrl: link,
        x: lng,
        y: lat,
        eventWindow: EventWindow(title: title, start: start, end: end, timeText: time),
        imageUrl: imageUrl,
        note: '이번 주 $kind · ${time.isNotEmpty ? time : periodLabel(today)}',
      );

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

class NearbyEventService {
  NearbyEventService({FirebaseFirestore? firestore}) : _firestore = firestore;

  final FirebaseFirestore? _firestore;

  static const String collection = 'nearby_events';

  /// 홈에서 보여 줄 거리 (직선 8km. 3×3칸이면 어느 방향이든 최소 약 9km까지 들어 있다)
  static const int nearMeters = 8000;

  /// 지도 칸 id (위도·경도 0.1도). 서버(functions/events.js cellId)와 같은 계산.
  static String cellId(double lat, double lng) => 'c${(lat * 10).floor()}_${(lng * 10).floor()}';

  /// [lat]/[lng]가 든 칸과 둘레 8칸
  static List<String> cellsAround(double lat, double lng) {
    final la = (lat * 10).floor();
    final ln = (lng * 10).floor();
    return [
      for (var dy = -1; dy <= 1; dy++)
        for (var dx = -1; dx <= 1; dx++) 'c${la + dy}_${ln + dx}',
    ];
  }

  /// 저장된 항목들 중 이번 주(오늘 ~ 6일 뒤)에 열리고 [maxMeters] 안인 행사, 가까운 순.
  /// (서버는 하루 한 번 모으므로 그사이 끝난 행사는 여기서 뺀다)
  static List<NearbyEvent> pickThisWeek(
    Iterable<Map<String, dynamic>> items, {
    required double lat,
    required double lng,
    required DateTime today,
    int maxMeters = nearMeters,
  }) {
    final day = DateTime(today.year, today.month, today.day);
    final weekEnd = day.add(const Duration(days: 6));
    final seen = <String>{};
    final events = <NearbyEvent>[];
    for (final map in items) {
      final event = NearbyEvent.fromMap(map);
      if (event == null) continue;
      if (event.end.isBefore(day) || event.start.isAfter(weekEnd)) continue;
      final meters = _meters(lat, lng, event.lat, event.lng).round();
      if (meters > maxMeters) continue;
      if (!seen.add(event.id.isEmpty ? '${event.title}_${event.start}' : event.id)) continue;
      events.add(NearbyEvent.fromMap(map, distanceMeters: meters)!);
    }
    events.sort((a, b) => a.distanceMeters.compareTo(b.distanceMeters));
    return events;
  }

  static double _meters(double lat1, double lng1, double lat2, double lng2) {
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(lat2 - lat1);
    final dLng = rad(lng2 - lng1);
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLng / 2), 2);
    return 2 * 6371000 * math.asin(math.sqrt(h));
  }

  // 같은 날 같은 위치면 다시 읽지 않는다 (탭을 오가거나 화면을 다시 그릴 때)
  static String? _cacheKey;
  static List<NearbyEvent>? _cache;

  /// 홈 위치 [center] 근처에서 이번 주 열리는 행사 (가까운 순)
  Future<List<NearbyEvent>> thisWeekNear(SelectedLocation center) async {
    final now = Kst.now();
    final today = DateTime(now.year, now.month, now.day);
    final key = '${center.y.toStringAsFixed(3)},${center.x.toStringAsFixed(3)},$today';
    if (_cacheKey == key && _cache != null) return _cache!;

    final db = _firestore ?? FirebaseFirestore.instance;
    final snapshots = await Future.wait([
      for (final id in cellsAround(center.y, center.x)) db.collection(collection).doc(id).get(),
    ]);
    final items = <Map<String, dynamic>>[
      for (final snapshot in snapshots)
        for (final item in (snapshot.data()?['items'] as List?) ?? const [])
          if (item is Map) Map<String, dynamic>.from(item),
    ];

    final events = pickThisWeek(items, lat: center.y, lng: center.x, today: today);
    _cacheKey = key;
    _cache = events;
    return events;
  }
}
