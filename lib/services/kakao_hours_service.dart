import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import 'google_places_service.dart';

/// 카카오맵에서 읽은 가게 정보 (2026-12-10): 영업시간·사진·평점·장점·시설·좌석·메뉴·방문자·지하철 출구·연락처
class KakaoPlaceHours {
  /// Google과 같은 모양 (여는 요일, 여는 분, 닫는 요일, 닫는 분), 일=0. 정보가 없으면 null
  final List<(int, int, int?, int?)>? periods;

  /// 사진 한 장 주소 (없으면 빈 글자)
  final String photo;

  /// 사진 여러 장 (최대 6장)
  final List<String> photos;

  /// 카카오맵 평점 (모르면 null)·리뷰 수
  final double? rating;
  final int reviews;

  /// 리뷰 장점 투표, 많은 순 (예: 분위기 40, 맛 32)
  final List<(String, int)> strengths;

  /// 시설: parking·pet·disabled → 있음/없음 (모르면 키가 없다)
  final Map<String, bool> facilities;

  /// 시설 아이콘 글 (예: 반려견동반, 주차장없음, 포장가능)
  final List<String> icons;

  /// 카카오 AI 요약 안내 (제목, 글) 예: ('기타', '화장실 남녀분리, 매장 내 화장실')
  final List<(String, String)> notes;

  /// 좌석 옵션 (예: 테라스, 단체석)
  final List<String> seats;

  /// 블로그 요약: 분위기·방문 목적·동반인
  final List<String> moods;
  final List<String> purposes;
  final List<String> companions;

  final List<String> tags;

  /// 카카오 AI가 쓴 가게 소개 (없으면 빈 글자)
  final String aiSummary;

  /// 메뉴 (이름, 가격(원) 모르면 null)
  final List<(String, int?)> menu;

  /// 요일(일=0)·시간(0~23)별 방문자 수, 모르면 -1. 없으면 null
  final List<List<int>>? visitors;

  /// 가까운 지하철역·출구·걸어서 몇 분 (없으면 null)
  final ({String station, String exit, int? minutes})? subway;

  final String phone;
  final String homepage;

  const KakaoPlaceHours({
    this.periods,
    this.photo = '',
    this.photos = const [],
    this.rating,
    this.reviews = 0,
    this.strengths = const [],
    this.facilities = const {},
    this.icons = const [],
    this.notes = const [],
    this.seats = const [],
    this.moods = const [],
    this.purposes = const [],
    this.companions = const [],
    this.tags = const [],
    this.aiSummary = '',
    this.menu = const [],
    this.visitors,
    this.subway,
    this.phone = '',
    this.homepage = '',
  });

  bool get hoursKnown => periods != null && periods!.isNotEmpty;

  /// 카카오맵 리뷰로 '믿을 만한 곳'인지 ([PlaceInfoService.isTrusted]와 같은 선: 평점 3.5 이상 + 식사·술집 25개, 카페·활동 15개)
  bool trustedFor(String slot) =>
      (rating ?? 0) >= 3.5 && reviews >= (slot == '식사' || slot == '술집' ? 25 : 15);

  /// 시설·안내·좌석·태그를 한데 모은 글 (조건 찾기용)
  String get _facts => [...icons, ...seats, ...tags, for (final (t, s) in notes) '$t $s'].join(' ');

  /// 반려견 동반 (모르면 null)
  bool? get petOk => facilities['pet'] ?? (_facts.contains('반려견동반') || _facts.contains('애견동반') ? true : null);

  /// 주차 (모르면 null). '주차장없음'·'전용 주차장 없음'은 false
  bool? get parkingOk {
    if (facilities['parking'] == true) return true;
    if (RegExp(r'주차장\s*없음|주차\s*불가|전용 주차장 없음').hasMatch(_facts)) return false;
    return facilities['parking'] == false ? false : null;
  }

  /// 단체석 있다고 적혀 있는지
  bool get groupSeats => seats.any((s) => s.contains('단체')) || _facts.contains('단체석');

  /// 매장 안 화장실이라고 적혀 있는지
  bool get toiletInside => RegExp(r'매장\s*내\s*화장실|내부 화장실|화장실 남녀분리').hasMatch(_facts);

  /// 대형·넓은 매장이라고 적혀 있는지
  bool get spacious => RegExp(r'대형카페|넓은|대형').hasMatch(_facts) || moods.any((m) => m.contains('넓'));

  /// 리뷰 장점([strengths]) 중 [name](맛·분위기·가성비·친절·주차)을 꼽은 비율 (리뷰 15개 미만이면 0)
  double strengthShare(String name) {
    if (reviews < 15) return 0;
    for (final (n, c) in strengths) {
      if (n == name) return c / reviews;
    }
    return 0;
  }

  /// 중요한 것(맛집·분위기·가성비)을 리뷰 장점으로 특히 많이 꼽은 곳인지 (2026-12-10 404곳 실측 위 4분의 1:
  /// 맛 39%·분위기 29%·가성비 15% 이상)
  bool strongIn(String priority) => switch (priority) {
        '맛집' => strengthShare('맛') >= 0.39,
        '분위기' => strengthShare('분위기') >= 0.29,
        '가성비' => strengthShare('가성비') >= 0.15,
        _ => false,
      };

  /// 메뉴 가격 중간값 (원, 모르면 null). 1인 예산 어림에 쓴다
  int? get medianPrice {
    final prices = [for (final (_, p) in menu) if (p != null && p >= 1000) p]..sort();
    if (prices.isEmpty) return null;
    return prices[prices.length ~/ 2];
  }

  /// [time] 시각 방문자 수가 그 가게 평소(요일·시간 중 0보다 큰 값의 평균)의 1.5배를 넘으면 붐비는 때
  bool busyAt(DateTime time) {
    final v = visitors;
    if (v == null || v.length != 7) return false;
    final all = [for (final day in v) for (final n in day) if (n > 0) n];
    if (all.length < 10) return false;
    final avg = all.reduce((a, b) => a + b) / all.length;
    final day = v[time.weekday % 7];
    if (time.hour >= day.length) return false;
    return day[time.hour] > avg * 1.5;
  }

  /// 장점 두 개까지 한 줄 (예: '분위기·맛 평이 많아요'), 없으면 빈 글자
  String get strengthLine {
    final top = [for (final (n, c) in strengths) if (c >= 3) n].take(2).toList();
    return top.isEmpty ? '' : '카카오맵 리뷰에서 ${top.join('·')} 평이 많아요';
  }

  /// [time]에 열었고 [stayMinutes]분 더 여는지 ([GooglePlace.isOpenFor]와 같은 계산). 모르면 true
  bool isOpenFor(DateTime time, {int stayMinutes = 60}) => GooglePlace(
        id: '',
        name: '',
        address: '',
        lat: 0,
        lng: 0,
        rating: null,
        userRatingCount: 0,
        primaryType: '',
        googleMapsUri: '',
        photoNames: const [],
        openPeriods: periods,
      ).isOpenFor(time, stayMinutes: stayMinutes);
}

/// Google에 영업시간이 없는 가게의 영업시간을 카카오맵에서 받는다 (2026-12-10 사용자 지적:
/// 밤 9시 코스에 오후 7시에 닫는 연희김밥이 '영업시간 확인'으로 들어갔다. "없으면 카카오맵에서라도 긁어와야지").
/// 카카오맵 장소 화면의 답은 브라우저에서 막혀서 서버 함수 kakaoPlaceHours(functions/kakao_hours.js)를 거친다.
/// 실패하면 빈 답 (예전처럼 '영업시간 확인'으로 남는다). 받은 값은 앱이 켜져 있는 동안만 기억한다.
class KakaoHoursService {
  KakaoHoursService._();

  /// 테스트용: 있으면 서버 대신 이것을 부른다
  @visibleForTesting
  static Future<Map<String, KakaoPlaceHours>> Function(List<String> ids)? fake;

  static final Map<String, KakaoPlaceHours> _memory = {};

  /// 이미 받은 것 (없으면 null)
  static KakaoPlaceHours? known(String kakaoId) => _memory[kakaoId];

  static Future<Map<String, KakaoPlaceHours>> fetch(List<String> kakaoIds) async {
    final ids = {for (final id in kakaoIds) if (RegExp(r'^\d+$').hasMatch(id)) id}.toList();
    final out = <String, KakaoPlaceHours>{for (final id in ids) if (_memory[id] != null) id: _memory[id]!};
    final missing = ids.where((id) => !out.containsKey(id)).toList();
    // Firebase를 안 켠 곳(테스트 등)에서는 묻지 않는다
    if (missing.isEmpty || (fake == null && Firebase.apps.isEmpty)) return out;
    // 2026-12-10 구글 대신 카카오맵만 쓰면서 같은 가게를 엔진·장소 정보가 동시에 묻는다: 묻는 중인 것은 같이 기다린다.
    // 서버는 한 번에 12곳까지 받는다
    final ask = missing.where((id) => !_inFlight.containsKey(id)).toList();
    for (var i = 0; i < ask.length; i += 12) {
      final chunk = ask.sublist(i, i + 12 > ask.length ? ask.length : i + 12);
      final request = () async {
        try {
          final got = fake != null ? await fake!(chunk) : await _ask(chunk);
          _memory.addAll(got);
          return got;
        } catch (e) {
          debugPrint('카카오맵 정보 받기 실패: $e');
          return const <String, KakaoPlaceHours>{};
        } finally {
          for (final id in chunk) {
            _inFlight.remove(id);
          }
        }
      }();
      for (final id in chunk) {
        _inFlight[id] = request.then((got) => got[id]);
      }
    }
    final waits = [for (final id in missing) if (_inFlight[id] case final f?) f.then((v) => (id, v))];
    for (final (id, v) in await Future.wait(waits)) {
      if (v != null) out[id] = v;
    }
    // 위에서 기다리는 사이 끝나 _inFlight에서 빠진 것
    for (final id in missing) {
      if (!out.containsKey(id) && _memory[id] != null) out[id] = _memory[id]!;
    }
    return out;
  }

  static final Map<String, Future<KakaoPlaceHours?>> _inFlight = {};

  static Future<Map<String, KakaoPlaceHours>> _ask(List<String> ids) async {
    final result = await FirebaseFunctions.instanceFor(region: 'asia-northeast3')
        .httpsCallable('kakaoPlaceHours', options: HttpsCallableOptions(timeout: const Duration(seconds: 8)))
        .call<Map<String, dynamic>>({'ids': ids});
    return parse(result.data);
  }

  @visibleForTesting
  static Map<String, KakaoPlaceHours> parse(Map<String, dynamic>? data) {
    final places = data?['places'];
    if (places is! Map) return const {};
    return {
      for (final e in places.entries)
        if (e.value is Map) e.key.toString(): placeOf(e.value as Map),
    };
  }

  static KakaoPlaceHours placeOf(Map m) {
    int? n(Object? v) => v is num ? v.toInt() : null;
    List<String> strings(Object? v) => [for (final s in (v is List ? v : const [])) if (s != null) s.toString()];
    List<Map> maps(Object? v) => [for (final s in (v is List ? v : const [])) if (s is Map) s];
    final subway = m['subway'];
    final visitors = m['visitors'];
    return KakaoPlaceHours(
      periods: m['periods'] is List
          ? [
              for (final p in m['periods'] as List)
                if (p is List && p.length == 4 && n(p[0]) != null && n(p[1]) != null) (n(p[0])!, n(p[1])!, n(p[2]), n(p[3])),
            ]
          : null,
      photo: m['photo']?.toString() ?? '',
      photos: strings(m['photos']),
      rating: (m['rating'] as num?)?.toDouble(),
      reviews: n(m['reviews']) ?? 0,
      strengths: [for (final s in maps(m['strengths'])) (s['name'].toString(), n(s['count']) ?? 0)],
      facilities: {
        if (m['facilities'] is Map)
          for (final e in (m['facilities'] as Map).entries)
            if (e.value is bool) e.key.toString(): e.value as bool,
      },
      icons: strings(m['icons']),
      notes: [for (final s in maps(m['notes'])) (s['title'].toString(), s['text'].toString())],
      seats: strings(m['seats']),
      moods: strings(m['moods']),
      purposes: strings(m['purposes']),
      companions: strings(m['companions']),
      tags: strings(m['tags']),
      aiSummary: m['aiSummary']?.toString() ?? '',
      menu: [for (final s in maps(m['menu'])) (s['name'].toString(), n(s['price']))],
      visitors: visitors is List && visitors.length == 7
          ? [for (final day in visitors) [for (final v in (day is List ? day : const [])) n(v) ?? -1]]
          : null,
      subway: subway is Map && subway['station'] != null
          ? (station: subway['station'].toString(), exit: subway['exit']?.toString() ?? '', minutes: n(subway['minutes']))
          : null,
      phone: m['phone']?.toString() ?? '',
      homepage: m['homepage']?.toString() ?? '',
    );
  }
}
