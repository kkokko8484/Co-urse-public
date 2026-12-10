import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import 'blog_activity_service.dart';
import 'gemini_service.dart';
import 'google_places_service.dart';
import 'kakao_local_service.dart';
import 'place_info_service.dart';
import '../utils/kst.dart';

/// 탐색 탭 'AI에게 장소 물어보기' (docs/specs/ai_course.md 탐색)
/// 코스가 아니라 조건에 맞는 장소 몇 곳을 찾는다. 코스는 장소에서 '이 장소로 코스 짜기'로 이어진다.
///
/// 1. AI가 문장을 읽는다: 어느 동네, 카카오 검색어, 조건 칩
/// 2. 코드가 그 동네 근처에서 실제 가게를 찾고 Google 평점·영업 정보를 붙인다
/// 3. 주차·단체석처럼 가게 정보로 알 수 없는 조건이 있으면, 후보마다 "가게 이름 + 조건"으로 블로그 후기를 찾는다
/// 4. AI가 후보 중에서 조건에 맞는 3~5곳을 고르고 이유를 쓴다. 후기에 근거가 있을 때만 그 조건을 맞다고 말한다
///    (가게 이름은 지어내지 않는다)

/// AI가 읽은 요청
class AiPlaceRequest {
  /// 말에 나온 동네·역·장소 이름 (없으면 빈 문자열 → 지금 위치)
  final String area;
  final List<String> queries;

  /// 화면에 보여 줄 조건 (예: 해산물, 혼밥, 주차)
  final List<String> conditions;

  /// "코스 짜줘"처럼 코스를 원했는지
  final bool wantsCourse;

  /// 후기로 확인할 조건 (주차·단체석·조용한 등 가게 정보로 알 수 없는 것)
  final List<String> checks;

  const AiPlaceRequest({
    required this.area,
    required this.queries,
    this.conditions = const [],
    this.wantsCourse = false,
    this.checks = const [],
  });
}

class AiPlacePick {
  final KakaoPlace place;
  final GooglePlace? info;
  final String reason;

  const AiPlacePick({required this.place, required this.info, required this.reason});
}

class AiPlaceAnswer {
  final String reply;

  /// 찾은 기준 동네 이름 (예: 부산역)
  final String areaName;
  final List<String> conditions;
  final List<AiPlacePick> places;
  final bool wantsCourse;

  const AiPlaceAnswer({
    required this.reply,
    required this.areaName,
    required this.conditions,
    required this.places,
    required this.wantsCourse,
  });
}

/// 사용자에게 그대로 보여 줄 수 있는 실패 이유
class AiPlaceException implements Exception {
  final String message;
  const AiPlaceException(this.message);

  @override
  String toString() => message;
}

class AiPlaceSearchService {
  static const String _system =
      '너는 한국에서 약속 장소를 찾아 주는 도우미다. 사용자의 말에서 조건을 읽고, '
      '가게 이름을 지어내지 말고 주어진 후보 안에서만 고른다. 확인할 수 없는 건 확인됐다고 말하지 않는다. 한국어로 답한다.';

  /// 근처에서 찾는 반경 (걸어서 20~25분)
  static const int radius = 2000;

  /// 평점을 붙여 AI에게 보여 줄 후보 수 (Google 조회 비용)
  static const int maxCandidates = 8;

  final KakaoLocalService _kakao;
  final PlaceInfoService _placeInfo;
  final BlogActivityService _blog;

  AiPlaceSearchService({KakaoLocalService? kakao, PlaceInfoService? placeInfo, BlogActivityService? blog})
      : _kakao = kakao ?? KakaoLocalService(),
        _placeInfo = placeInfo ?? PlaceInfoService(),
        _blog = blog ?? BlogActivityService();

  /// [request]: 이번 말. [earlier]: 앞서 한 말들 (이어서 "더 싼 데는?"처럼 물을 때 조건을 이어 간다)
  /// [here]: 지금 기준 위치 (말에 동네가 없으면 여기 근처). [keep]: 탐색에 보여 줄 장소만 (마트·병원 제외)
  Future<AiPlaceAnswer> ask(
    String request, {
    List<String> earlier = const [],
    SelectedLocation? here,
    required bool Function(KakaoPlace place) keep,
    Set<String> exclude = const {},
  }) async {
    final read = await understand(request, earlier: earlier, hereName: here?.displayName);
    if (read == null) throw const AiPlaceException('지금은 AI가 답하지 못했어요. 잠시 후 다시 물어봐 주세요.');
    if (read.queries.isEmpty) {
      throw const AiPlaceException('어떤 곳을 찾는지 말해 주세요. 예: "성수동 조용한 카페", "부산역 해산물 맛집"');
    }

    final center = read.area.isEmpty ? here : await resolveArea(read.area, near: here) ?? here;
    if (center == null) {
      throw const AiPlaceException('어느 동네에서 찾을지 같이 말해 주세요. 예: "성수동에서 조용한 카페"');
    }
    final areaName = read.area.isNotEmpty ? read.area : center.displayName;

    // 검색어마다 근처 가게를 찾고 번갈아 섞는다 (한 검색어 결과만 몰리지 않게)
    final lists = await Future.wait([
      for (final q in read.queries)
        _kakao.searchKeyword(q, size: 15, x: center.x, y: center.y, radius: radius).catchError((Object e) {
          debugPrint('AI 장소 검색 실패 ($q): $e');
          return <KakaoPlace>[];
        }),
    ]);
    final found = <String, KakaoPlace>{};
    for (var i = 0; i < 15; i++) {
      for (final list in lists) {
        if (i < list.length && keep(list[i]) && !exclude.contains(list[i].name)) {
          found.putIfAbsent(list[i].id, () => list[i]);
        }
      }
    }
    if (found.isEmpty) {
      throw AiPlaceException('$areaName 근처에서 맞는 곳을 찾지 못했어요. 조건을 조금 넓혀서 물어봐 주세요.');
    }

    // 폐업·휴업은 빼고 평점·가격·영업 정보를 붙인다
    final candidates = found.values.take(maxCandidates).toList();
    final infos = await _placeInfo.lookupAll(candidates);
    final open = [
      for (final p in candidates)
        if (!_closed(infos[PlaceInfoService.keyOf(p)])) (place: p, info: infos[PlaceInfoService.keyOf(p)]),
    ];
    if (open.isEmpty) throw AiPlaceException('$areaName 근처에서 지금 영업하는 곳을 찾지 못했어요.');

    // 가게 정보로 알 수 없는 조건은 후기에서 근거를 찾는다 (후보마다 블로그 검색 1번, 동시에)
    final reviews = <String, List<String>>{};
    if (read.checks.isNotEmpty) {
      final found = await Future.wait([for (final c in open) _blog.reviewSnippets(c.place, read.checks)]);
      for (var i = 0; i < open.length; i++) {
        if (found[i].isNotEmpty) reviews[open[i].place.id] = found[i];
      }
    }

    final picked = await pick(
      request,
      earlier: earlier,
      conditions: read.conditions,
      checks: read.checks,
      reviews: reviews,
      candidates: open,
    );
    final places = picked?.picks ?? _fallback(open);

    return AiPlaceAnswer(
      reply: (picked?.reply ?? '').isNotEmpty ? picked!.reply : '$areaName 근처에서 찾은 곳이에요.',
      areaName: areaName,
      conditions: read.conditions,
      places: places,
      wantsCourse: read.wantsCourse,
    );
  }

  static bool _closed(GooglePlace? info) =>
      info != null && (info.businessStatus == 'CLOSED_PERMANENTLY' || info.businessStatus == 'CLOSED_TEMPORARILY');

  /// AI가 못 골랐을 때: 평점이 믿을 만한 곳 먼저, 나머지는 검색 순서대로 4곳
  static List<AiPlacePick> _fallback(List<({KakaoPlace place, GooglePlace? info})> open) {
    double score(GooglePlace? i) =>
        i != null && PlaceInfoService.ratingReliable(i.rating, i.userRatingCount) ? i.rating! : 0;
    final sorted = List.of(open)..sort((a, b) => score(b.info).compareTo(score(a.info)));
    return [for (final c in sorted.take(4)) AiPlacePick(place: c.place, info: c.info, reason: '')];
  }

  /// 1단계: 문장 → 동네, 검색어, 조건. 실패하면 null.
  Future<AiPlaceRequest?> understand(String request, {List<String> earlier = const [], String? hereName}) async {
    final schema = Schema.object(properties: {
      'area': Schema.string(description: '말에 나온 동네·역·장소 이름 (예: 부산역, 성수동, 롯데월드). 없으면 빈 문자열'),
      'queries': Schema.array(
        items: Schema.string(),
        description: '카카오맵에서 가게를 찾을 짧은 검색어 1~3개 (2~10자, 동네 이름은 넣지 않음). 예: 해산물, 조개구이, 횟집',
      ),
      'conditions': Schema.array(
        items: Schema.string(),
        description: '사용자가 말한 조건을 짧게 (각 2~6자, 최대 4개). 예: 해산물, 혼밥, 주차, 조용한',
      ),
      'wantsCourse': Schema.boolean(description: '여러 곳을 잇는 코스·일정을 원했으면 true'),
      'checks': Schema.array(
        items: Schema.string(),
        description: '가게 종류·평점·거리로는 알 수 없어 후기로 확인해야 하는 조건 (각 2~5자, 최대 2개). '
            '예: 주차, 단체석, 조용한, 콘센트, 혼밥. 없으면 빈 목록',
      ),
    }, optionalProperties: ['conditions', 'wantsCourse', 'checks']);

    final prompt = '''
약속 장소를 찾으려는 사용자의 말을 읽어 줘.
${earlier.isEmpty ? '' : '앞서 한 말: ${earlier.map((e) => '"$e"').join(', ')}\n이번 말이 앞의 말을 이어서 좁히는 거면 앞의 조건(동네·종류)을 이어 가.\n'}이번 말: "$request"
${hereName == null ? '' : '지금 기준 위치: $hereName (말에 동네가 없으면 area는 빈 문자열)'}

규칙:
- 검색어는 가게 종류나 메뉴 (예: "조용한 카페" → 카페, 북카페). "맛집"만 쓰지 말고 음식 종류로.
- 코스를 원해도 첫 장소(보통 식사)를 찾을 검색어로.
- 장소를 찾는 말이 아니면 queries는 빈 목록.
''';
    try {
      final json = await GeminiService.generateJson(prompt, schema: schema, systemInstruction: _system);
      List<String> strings(Object? v, int maxLen, int maxCount) => [
            for (final s in (v as List<dynamic>? ?? []))
              if (s.toString().trim().isNotEmpty && s.toString().trim().length <= maxLen) s.toString().trim(),
          ].take(maxCount).toList();
      return AiPlaceRequest(
        area: json['area']?.toString().trim() ?? '',
        queries: strings(json['queries'], 15, 3),
        conditions: strings(json['conditions'], 8, 4),
        wantsCourse: json['wantsCourse'] == true,
        checks: strings(json['checks'], 6, 2),
      );
    } catch (e) {
      debugPrint('AI 장소 요청 읽기 실패: $e');
      return null;
    }
  }

  /// 3단계: 후보 중에서 조건에 맞는 3~5곳과 이유. 실패하면 null.
  Future<({String reply, List<AiPlacePick> picks})?> pick(
    String request, {
    List<String> earlier = const [],
    List<String> conditions = const [],
    List<String> checks = const [],
    Map<String, List<String>> reviews = const {},
    required List<({KakaoPlace place, GooglePlace? info})> candidates,
  }) async {
    final now = Kst.now();
    final lines = [
      for (var i = 0; i < candidates.length; i++)
        () {
          final c = candidates[i];
          final info = c.info;
          return [
            'p$i. ${c.place.name}',
            c.place.categoryName.split('>').last.trim(),
            if (c.place.distance > 0) '${c.place.distance}m',
            if (info != null) PlaceInfoService.summaryFor(info),
            if (info?.openPeriods != null && !info!.isOpenFor(now)) '지금 영업 안 함',
            if (reviews[c.place.id] case final r?) '후기: ${r.join(' | ')}',
          ].where((s) => s.isNotEmpty).join(' / ');
        }(),
    ];

    final schema = Schema.object(properties: {
      'reply': Schema.string(
        description: '사용자에게 할 짧은 답. 해요체 한 문장, 35자 이내 (예: "성수동에서 인기 많은 카페 3곳이에요"). '
            '후기로 확인 못 한 조건이 있을 때만 짧은 한 문장을 더해 (예: "주차는 가게에 확인해 주세요")',
      ),
      'picks': Schema.array(
        items: Schema.object(properties: {
          'id': Schema.string(description: '후보 번호 (예: p0)'),
          'reason': Schema.string(
            description: '이 곳을 고른 이유를 짧은 한 구절로, 20자 안팎 (예: "수플레 후기가 많은 인기 카페"). 후보 정보와 조건으로만',
          ),
        }),
      ),
    });

    final prompt = '''
사용자가 찾는 것: "$request"${earlier.isEmpty ? '' : ' (앞서 한 말: ${earlier.join(' / ')})'}
${conditions.isEmpty ? '' : '조건: ${conditions.join(', ')}\n'}지금: ${now.month}월 ${now.day}일 ${now.hour}시

${checks.isEmpty ? '' : '후기로 확인할 조건: ${checks.join(', ')}\n'}
후보 (이름 / 종류 / 거리 / 평점·가격 / 영업 / 블로그 후기 조각):
${lines.join('\n')}

조건에 가장 맞는 3~5곳을 좋은 순서로 골라 줘.
- 종류가 조건과 안 맞는 곳은 빼. 리뷰가 적은 평점은 믿지 마.
- 후기로 확인할 조건은 후기 조각에 근거가 있는 곳을 먼저 골라. 이유에 "후기에 '주차 가능' 언급"처럼 근거를 짧게 써.
- 후기에 근거가 없으면 그 조건을 맞는다고 말하지 마. 답(reply)에 "주차는 후기로 확인 못 한 곳도 있어요"처럼 알려 줘.
- 답과 이유는 짧고 부드럽게. "추천해 드립니다", "확인 부탁드립니다" 같은 딱딱한 말투는 쓰지 마.
''';
    try {
      final json = await GeminiService.generateJson(prompt, schema: schema, systemInstruction: _system);
      final picks = <AiPlacePick>[];
      for (final item in (json['picks'] as List<dynamic>? ?? [])) {
        if (item is! Map<String, dynamic>) continue;
        final index = int.tryParse(item['id']?.toString().replaceAll('p', '') ?? '');
        if (index == null || index < 0 || index >= candidates.length) continue;
        final c = candidates[index];
        if (picks.any((p) => p.place.id == c.place.id)) continue;
        picks.add(AiPlacePick(place: c.place, info: c.info, reason: item['reason']?.toString().trim() ?? ''));
      }
      if (picks.isEmpty) return null;
      return (reply: json['reply']?.toString().trim() ?? '', picks: picks.take(5).toList());
    } catch (e) {
      debugPrint('AI 장소 고르기 실패: $e');
      return null;
    }
  }

  /// 말에 나온 동네·역·장소 이름 → 위치. 못 찾으면 null.
  Future<SelectedLocation?> resolveArea(String area, {SelectedLocation? near}) async {
    final query = area.replaceAll(' ', '');
    if (near != null && near.displayName.replaceAll(' ', '').startsWith(query)) return near;
    try {
      if (query.endsWith('역')) {
        final stations = await _kakao.searchKeyword(query, size: 5);
        final station = stations.where((p) => p.categoryGroupCode == 'SW8').firstOrNull ?? stations.firstOrNull;
        if (station != null) return _toLocation(area, station.x, station.y, station.roadAddressName, station.addressName);
      }
      final addresses = await _kakao.searchAddress(area);
      final address = addresses.firstOrNull;
      if (address != null) return _toLocation(area, address.x, address.y, address.roadAddressName, address.addressName);

      final places = await _kakao.searchKeyword(area, size: 1);
      final place = places.firstOrNull;
      if (place != null) return _toLocation(area, place.x, place.y, place.roadAddressName, place.addressName);
    } catch (e) {
      debugPrint('AI 장소 동네 찾기 실패 ($area): $e');
    }
    return null;
  }

  static SelectedLocation _toLocation(String name, double x, double y, String road, String address) =>
      SelectedLocation(displayName: name, address: road.isNotEmpty ? road : address, x: x, y: y);
}
