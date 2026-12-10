import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/foundation.dart';

import '../models/models.dart';
import 'ai_place_search_service.dart';
import 'gemini_service.dart';
import 'google_places_service.dart';
import 'kakao_local_service.dart';
import 'place_info_service.dart';

/// 캡처 속 가게 하나 (AI가 사진에서 읽은 것)
class CaptureRead {
  /// 가게 이름 (지점명은 빼고, 사진에 보이는 그대로)
  final String name;

  /// 같은 가게의 다른 표기 (영어↔한글, 예: ONION → 어니언)
  final List<String> aliases;

  /// 지점명 (예: 성수점). 없으면 빈 문자열
  final String branch;

  /// 사진에 보이는 위치 단서 (동네·역·주소). 없으면 빈 문자열
  final String area;

  /// 가게 종류 (예: 카페). 모르면 빈 문자열
  final String category;

  /// 사진 어디서 읽었는지 (예: 게시물 위치 태그). 모르면 빈 문자열
  final String evidence;

  const CaptureRead({
    required this.name,
    this.aliases = const [],
    this.branch = '',
    this.area = '',
    this.category = '',
    this.evidence = '',
  });

  /// "어니언 성수점"
  String get label => [name, branch].where((s) => s.isNotEmpty).join(' ');
}

/// 캡처로 장소 찾기 (2026-12-07, docs/specs/capture_place.md)
/// 인스타·블로그·지도 앱 캡처나 간판 사진에서 가게 이름을 읽고(Gemini가 사진을 직접 본다) 카카오맵에서 찾는다.
/// - 이름이 맞는 가게만 보여 준다 (이름이 안 맞으면 동네가 같아도 다른 가게로 본다).
/// - 지점이 여러 곳인데 사진에 지점·동네 단서가 없으면 같은 이름 가게를 3곳까지 보여 주고 확인해 달라고 한다.
/// - 사진은 이름을 읽는 데만 쓰고 저장하지 않는다.
class CapturePlaceService {
  /// 사진을 줄여 보내는 크기 (긴 변, 글자가 읽힐 만큼)
  static const double maxSide = 1600;

  /// 사진 읽기 시간 한도 (사진은 글보다 오래 걸린다)
  static const Duration readTimeout = Duration(seconds: 25);

  /// 한 번에 찾을 가게 수 (사진에서 읽은 것)
  static const int maxReads = 3;

  /// 보여 줄 장소 수
  static const int maxPlaces = 5;

  static const String _system =
      '너는 사진 속 글자에서 가게 이름을 읽는 도우미다. 사진에 실제로 보이는 글자만 쓰고, 보이지 않는 가게 이름을 지어내지 않는다. 한국어로 답한다.';

  /// 가게 이름이 아닌 흔한 말 (해시태그·검색어)
  static const Set<String> _generic = {
    '맛집', '카페', '식당', '술집', '레스토랑', '베이커리', '디저트', '핫플', '핫플레이스', '데이트', '데이트코스', '브런치',
    '맛집추천', '카페추천', '인스타', '인스타그램', '블로그', '네이버', '카카오맵', '지도', '저장', '공유',
  };

  final KakaoLocalService _kakao;
  final PlaceInfoService _placeInfo;

  /// 테스트에서 AI 대신 (null을 돌려주면 AI가 실패한 것)
  final Future<List<CaptureRead>?> Function(Uint8List bytes, String mimeType)? reader;

  CapturePlaceService({KakaoLocalService? kakao, PlaceInfoService? placeInfo, this.reader})
      : _kakao = kakao ?? KakaoLocalService(),
        _placeInfo = placeInfo ?? PlaceInfoService();

  /// 사진 형식 (Gemini가 읽는 PNG·JPEG·WEBP·HEIC). 모르는 형식이면 null
  static String? mimeOf(Uint8List bytes) {
    bool at(int offset, List<int> sig) {
      if (bytes.length < offset + sig.length) return false;
      for (var i = 0; i < sig.length; i++) {
        if (bytes[offset + i] != sig[i]) return false;
      }
      return true;
    }

    if (at(0, const [0x89, 0x50, 0x4E, 0x47])) return 'image/png';
    if (at(0, const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
    if (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits)) return 'image/webp';
    if (at(4, 'ftyp'.codeUnits) && bytes.length >= 12) {
      final brand = String.fromCharCodes(bytes.sublist(8, 12));
      if (const {'heic', 'heix', 'hevc', 'hevx', 'heim', 'heis'}.contains(brand)) return 'image/heic';
      if (const {'mif1', 'msf1'}.contains(brand)) return 'image/heif';
    }
    return null;
  }

  /// 비교용: 소문자, 띄어쓰기·기호 없이
  static String norm(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'''[\s\-_.,·•()\[\]{}&/!?~+#@:;'"’“”|<>]'''), '');

  /// AI 답(JSON) → 읽은 가게들. 흔한 말·해시태그·같은 가게 겹침은 뺀다.
  static List<CaptureRead> parse(Map<String, dynamic> json) {
    final result = <CaptureRead>[];
    final seen = <String>{};
    String text(Object? v, int max) {
      final s = v is String ? v.trim() : '';
      return s.length <= max ? s : '';
    }

    for (final raw in (json['places'] is List ? json['places'] as List : const [])) {
      if (raw is! Map) continue;
      var name = text(raw['name'], 40);
      if (name.startsWith('#')) continue;
      name = name.replaceAll(RegExp(r'\s+'), ' ');
      final key = norm(name);
      if (key.length < 2 || _generic.contains(key)) continue;
      final branch = text(raw['branch'], 20);
      if (!seen.add('$key|${norm(branch)}')) continue;
      result.add(CaptureRead(
        name: name,
        aliases: [
          for (final a in (raw['aliases'] is List ? raw['aliases'] as List : const []))
            if (a is String && norm(a).length >= 2 && norm(a) != key && a.trim().length <= 40) a.trim(),
        ].take(2).toList(),
        branch: branch,
        area: text(raw['area'], 30),
        category: text(raw['category'], 15),
        evidence: text(raw['evidence'], 30),
      ));
      if (result.length >= maxReads) break;
    }
    return result;
  }

  /// [place]가 [read]와 같은 가게일 점수. 이름이 맞지 않으면 0 (보여 주지 않는다).
  /// 이름: 같으면 3, 앞부분이 같으면 2.5, 들어 있으면 2, 거꾸로 들어 있으면 1.5.
  /// 카카오 이름 앞에 그 가게 동네가 붙어 있으면(성수동대림창고갤러리) 떼고도 비교한다.
  /// 지점명이 가게 이름에 있으면 +1.5 (주소에만 있으면 +0.5), 동네가 주소·이름에 있으면 +1, 종류가 맞으면 +0.3.
  /// 지점명·동네는 이름에서 가게 이름을 뺀 나머지에서 찾는다 (연남토마 강남점이 '연남동' 동네 점수를 받지 않게).
  static double score(CaptureRead read, KakaoPlace place) {
    final name = norm(place.name);
    if (name.length < 2) return 0;
    final bare = _withoutAreaPrefix(name, place);
    var best = 0.0;
    var rest = '';
    for (final want in [read.name, ...read.aliases].map(norm).where((s) => s.length >= 2)) {
      final full = want + norm(read.branch);
      for (final n in [name, if (bare != null) bare]) {
        final s = n == want || n == full
            ? 3.0
            : n.startsWith(want)
                ? 2.5
                : n.contains(want)
                    ? 2.0
                    : want.contains(n)
                        ? 1.5
                        : 0.0;
        if (s > best) {
          best = s;
          rest = n.contains(want) ? n.replaceFirst(want, '') : '';
        }
      }
    }
    if (best == 0) return 0;

    final address = norm('${place.addressName} ${place.roadAddressName}');
    final branch = norm(read.branch).replaceAll(RegExp(r'(본점|지점|점)$'), '');
    if (branch.length >= 2) {
      if (rest.contains(branch)) {
        best += 1.5;
      } else if (address.contains(branch)) {
        best += 0.5;
      }
    }
    final area = norm(read.area).replaceAll(RegExp(r'(역|동|구|시)$'), '');
    if (area.length >= 2 && (address.contains(area) || rest.contains(area))) best += 1;
    if (read.category.isNotEmpty && place.categoryName.contains(read.category)) best += 0.3;
    return best;
  }

  /// 카카오 이름([name], 비교용) 앞에 붙은 그 가게 동네를 뗀 이름 (성수동대림창고갤러리 → 대림창고갤러리).
  /// 동네는 가게 주소의 구·동에서 (성수동2가 → 성수동2가·성수동·성수). 붙어 있지 않으면 null
  static String? _withoutAreaPrefix(String name, KakaoPlace place) {
    for (final word in place.addressName.trim().split(RegExp(r'\s+')).skip(1)) {
      if (!RegExp(r'(구|동|가|읍|면|리)$').hasMatch(word)) continue;
      final dong = norm(word.replaceFirst(RegExp(r'\d+가$'), ''));
      for (final prefix in {norm(word), dong, dong.replaceFirst(RegExp(r'(구|동|읍|면|리)$'), '')}) {
        if (prefix.length >= 2 && name.length - prefix.length >= 2 && name.startsWith(prefix)) {
          return name.substring(prefix.length);
        }
      }
    }
    return null;
  }

  /// 카카오맵에서 [read]에 맞는 가게. 한 곳으로 좁혀지면 1곳, 같은 점수의 같은 이름 가게가 여럿이면 3곳까지
  /// (기준 위치가 있으면 가까운 순).
  Future<List<KakaoPlace>> match(
    CaptureRead read, {
    SelectedLocation? here,
    required bool Function(KakaoPlace place) keep,
  }) async {
    final names = [read.name, ...read.aliases];
    final queries = <String>{
      for (final n in names) [n, read.branch].where((s) => s.isNotEmpty).join(' '),
      if (read.area.isNotEmpty) '${read.area} ${read.name}',
      read.name,
    }.take(4).toList();
    final lists = await Future.wait([
      for (final q in queries)
        _kakao.searchKeyword(q, size: 15, x: here?.x, y: here?.y).catchError((Object e) {
          debugPrint('캡처 가게 검색 실패 ($q): $e');
          return <KakaoPlace>[];
        }),
    ]);
    final found = <String, KakaoPlace>{};
    for (final list in lists) {
      for (final p in list) {
        found.putIfAbsent(p.id, () => p);
      }
    }
    final scored = [
      for (final p in found.values)
        if (keep(p)) (place: p, score: score(read, p)),
    ].where((s) => s.score > 0).toList()
      ..sort((a, b) {
        final byScore = b.score.compareTo(a.score);
        if (byScore != 0) return byScore;
        // 같은 점수면 가까운 곳 (거리를 모르면 검색 순서)
        if (a.place.distance > 0 && b.place.distance > 0) return a.place.distance.compareTo(b.place.distance);
        return 0;
      });
    if (scored.isEmpty) return const [];
    final top = scored.first.score;
    return [
      for (final s in scored)
        if (top - s.score < 0.01) s.place,
    ].take(3).toList();
  }

  /// 사진 → 가게 찾기. 사용자에게 보여 줄 수 있는 실패는 [AiPlaceException]
  Future<AiPlaceAnswer> find(
    Uint8List bytes, {
    SelectedLocation? here,
    required bool Function(KakaoPlace place) keep,
  }) async {
    final mime = mimeOf(bytes);
    if (mime == null) {
      throw const AiPlaceException('이 사진 형식은 읽을 수 없어요. 화면 캡처(PNG·JPG)로 다시 골라 주세요.');
    }
    if (bytes.length > 15 * 1024 * 1024) {
      throw const AiPlaceException('사진이 너무 커요. 화면 캡처로 다시 골라 주세요.');
    }
    final reads = await (reader ?? _read)(bytes, mime);
    if (reads == null) throw const AiPlaceException('지금은 AI가 사진을 읽지 못했어요. 잠시 후 다시 해 주세요.');
    if (reads.isEmpty) {
      throw const AiPlaceException('사진에서 가게 이름을 찾지 못했어요. 가게 이름이 보이게 캡처해서 다시 골라 주세요.');
    }

    final matched = await Future.wait([for (final r in reads) match(r, here: here, keep: keep)]);
    final picks = <AiPlacePick>[];
    final seen = <String>{};
    final misses = <String>[];
    var manyBranches = false;
    for (var i = 0; i < reads.length; i++) {
      final read = reads[i];
      final places = matched[i];
      if (places.isEmpty) {
        misses.add(read.label);
        continue;
      }
      final many = places.length > 1;
      if (many) manyBranches = true;
      for (final p in places) {
        if (!seen.add(p.id)) continue;
        picks.add(AiPlacePick(place: p, info: null, reason: reasonFor(read, many: many)));
      }
    }
    if (picks.isEmpty) {
      throw AiPlaceException('사진에서 ${misses.map((m) => '"$m"').join(', ')}${_objectParticle(misses.last)} '
          '읽었는데 카카오맵에서 찾지 못했어요. 가게 이름으로 검색해 보세요.');
    }

    // 평점·사진·영업 정보를 붙이고 폐업한 곳은 뺀다 (못 받으면 그대로 보여 준다)
    final shown = picks.take(maxPlaces).toList();
    Map<String, GooglePlace?> infos = const {};
    try {
      infos = await _placeInfo.lookupAll([for (final p in shown) p.place]);
    } catch (e) {
      debugPrint('캡처 가게 정보 조회 실패: $e');
    }
    final closed = <String>[];
    final places = <AiPlacePick>[];
    for (final p in shown) {
      final info = infos[PlaceInfoService.keyOf(p.place)];
      if (info?.businessStatus == 'CLOSED_PERMANENTLY') {
        closed.add(p.place.name);
        continue;
      }
      places.add(AiPlacePick(place: p.place, info: info, reason: p.reason));
    }
    if (places.isEmpty) {
      throw AiPlaceException('캡처 속 ${closed.first}${_topicParticle(closed.first)} 폐업한 것으로 나와요.');
    }

    final reply = [
      if (places.length == 1)
        '캡처 속 가게는 이곳 같아요.'
      else if (manyBranches && reads.length == 1)
        '"${reads.first.name}" 지점이 여러 곳이에요. 캡처 속 지점이 맞는지 확인해 주세요.'
      else
        '캡처에서 ${places.length}곳을 찾았어요.',
      if (misses.isNotEmpty) '(${misses.map((m) => '"$m"').join(', ')}${_topicParticle(misses.last)} 카카오맵에서 찾지 못했어요)',
      if (closed.isNotEmpty) '(${closed.join(', ')}${_topicParticle(closed.last)} 폐업으로 나와서 뺐어요)',
    ].join(' ');
    return AiPlaceAnswer(
      reply: reply,
      // 사진에 동네가 없으면 찾은 곳의 동네 (지점 여러 곳이 여러 동네에 흩어져 있으면 비운다)
      areaName: reads.first.area.isNotEmpty ? reads.first.area : _sharedDistrict(places),
      conditions: [for (final r in reads) r.label],
      places: places,
      wantsCourse: false,
    );
  }

  /// 카드의 한 줄: 캡처 속 "어니언 성수점" (게시물 위치 태그)
  static String reasonFor(CaptureRead read, {required bool many}) {
    final where = read.evidence.isEmpty ? '' : ' (${read.evidence})';
    return '캡처 속 "${read.label}"$where${many ? ' · 지점이 여러 곳이라 주소를 확인해 주세요' : ''}';
  }

  static String _districtOf(KakaoPlace place) {
    final parts = place.addressName.trim().split(RegExp(r'\s+'));
    if (parts.length >= 3) return parts[2];
    return parts.length >= 2 ? parts[1] : '';
  }

  /// 찾은 곳들이 모두 같은 동네면 그 동네, 아니면 빈 문자열
  static String _sharedDistrict(List<AiPlacePick> places) {
    final districts = {for (final p in places) _districtOf(p.place)};
    return districts.length == 1 ? districts.first : '';
  }

  /// 받침이 있으면 '은', 없으면 '는' (한글로 끝나지 않으면 '은(는)')
  static String _topicParticle(String word) {
    if (word.isEmpty) return '은(는)';
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return '은(는)';
    return (code - 0xAC00) % 28 == 0 ? '는' : '은';
  }

  /// 받침이 있으면 '을', 없으면 '를'
  static String _objectParticle(String word) {
    if (word.isEmpty) return '을';
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return '을(를)';
    return (code - 0xAC00) % 28 == 0 ? '를' : '을';
  }

  Future<List<CaptureRead>?> _read(Uint8List bytes, String mimeType) async {
    final schema = Schema.object(properties: {
      'places': Schema.array(
        items: Schema.object(
          properties: {
            'name': Schema.string(description: '가게 이름 (지점명은 빼고). 사진에 보이는 글자 그대로'),
            'aliases': Schema.array(
              items: Schema.string(),
              description: '같은 가게의 다른 표기 (영어↔한글, 예: ONION → 어니언). 최대 2개, 없으면 빈 목록',
            ),
            'branch': Schema.string(description: '지점명 (예: 성수점, 강남역점). 없으면 빈 문자열'),
            'area': Schema.string(description: '사진에 보이는 위치 단서: 동네·역·주소 (예: 성수동, 강남역). 없으면 빈 문자열'),
            'category': Schema.string(description: '가게 종류를 짧게 (예: 카페, 한식, 이자카야, 방탈출). 모르면 빈 문자열'),
            'evidence': Schema.string(description: '이름을 읽은 곳을 짧게 (예: 게시물 위치 태그, 간판, 지도 앱 가게 이름)'),
          },
          optionalProperties: ['aliases', 'branch', 'area', 'category', 'evidence'],
        ),
        description: '사진 속 가게 (최대 3곳, 크게·가운데 나온 곳부터). 없으면 빈 목록',
      ),
    });
    const prompt = '''
이 사진은 사용자가 가 보고 싶은 가게를 캡처한 화면이야 (인스타그램·블로그·유튜브·지도 앱 화면이나 간판 사진).
사진에 보이는 글자에서 가게(식당·카페·술집·놀거리) 이름을 찾아 줘.

규칙:
- 사진에 글자로 보이는 이름만 써. 보이지 않는 이름을 짐작해서 지어내지 마.
- 해시태그(#성수카페)나 '맛집', '카페 추천' 같은 흔한 말은 가게 이름이 아니야.
- 게시물 위치 태그, 지도 앱의 가게 이름, 간판, 본문에 적힌 상호를 찾아.
- 지점명(○○점)은 branch에 따로 적어.
- 동네·역·주소가 보이면 area에 적어.
- 가게 이름이 하나도 없으면 places는 빈 목록.
''';
    try {
      final json = await GeminiService.generateJsonWithImage(
        prompt,
        bytes: bytes,
        mimeType: mimeType,
        schema: schema,
        systemInstruction: _system,
        timeout: readTimeout,
      );
      return parse(json);
    } catch (e) {
      debugPrint('캡처 읽기 실패: $e');
      return null;
    }
  }
}
