import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/api_keys.dart';
import 'kakao_local_service.dart';
import 'place_info_service.dart';

/// 블로그 글로 가게가 아직 영업 중인지 확인한다. (docs/specs/ai_course.md 4번)
/// - Google에 없는 가게는 폐업 여부를 알 수 없어서, 최근 [recentMonths]개월 안에
///   가게 이름이 들어간 블로그 글이 있는지로 판단한다.
/// - 글 내용은 보여 주지 않고 '최근 글이 있는지'만 본다. 협찬 글이어도 그 가게가 열려 있다는 근거는 된다.
/// - 실패하면 null (모르면 빼지 않는다).
/// - 같은 검색으로 최근 [popularDays]일 안의 글 수도 센다. (후보를 좋은 순으로 모을 때 '요즘 인기' 점수)
class BlogActivityService {
  static const String _url = 'https://dapi.kakao.com/v2/search/blog';
  static const int recentMonths = 12;
  static const int popularDays = 90;

  /// 카카오 가게 id → (최근 [recentMonths]개월 글 있음, 최근 [popularDays]일 글 수) (앱이 켜져 있는 동안만)
  static final Map<String, ({bool recent, int recentPosts})> _cache = {};

  Future<bool?> hasRecentPost(KakaoPlace place, {DateTime? now}) async =>
      (await activity(place, now: now))?.recent;

  /// 최근 [popularDays]일 안에 가게 이름이 들어간 블로그 글 수 (최대 50). 모르면 null.
  Future<int?> recentPostCount(KakaoPlace place, {DateTime? now}) async =>
      (await activity(place, now: now))?.recentPosts;

  Future<({bool recent, int recentPosts})?> activity(KakaoPlace place, {DateTime? now}) async {
    if (ApiKeys.kakaoRestApiKey.isEmpty) return null;
    final key = PlaceInfoService.keyOf(place);
    if (_cache.containsKey(key)) return _cache[key];

    final core = PlaceInfoService.coreName(place.name);
    if (core.isEmpty) return null;

    // 같은 이름의 다른 동네 가게를 줄이려고 시·구 이름을 붙인다. 예: "리엠피레 광명시"
    final parts = place.addressName.split(' ');
    final region = parts.length >= 2 ? parts[1] : '';
    final query = region.isEmpty ? place.name : '${place.name} $region';

    try {
      final uri = Uri.parse(_url).replace(queryParameters: {
        'query': query,
        'sort': 'recency',
        // 최신순 앞쪽에 이름 없는 엉뚱한 글이 섞일 수 있고, 최근 글 수도 세야 해서 최대(50)로 받는다.
        'size': '50',
      });
      final response = await http.get(uri, headers: {
        'Authorization': 'KakaoAK ${ApiKeys.kakaoRestApiKey}',
      });
      if (response.statusCode != 200) {
        debugPrint('블로그 검색 실패 (${place.name}): ${response.statusCode}');
        return null;
      }

      final documents = (jsonDecode(response.body) as Map<String, dynamic>)['documents'];
      if (documents is! List) return null;

      final posts = [
        for (final d in documents.whereType<Map<String, dynamic>>())
          (
            '${d['title'] ?? ''} ${d['contents'] ?? ''}',
            DateTime.tryParse(d['datetime']?.toString() ?? ''),
          ),
      ];
      final at = now ?? DateTime.now();
      final result = (
        recent: isRecent(posts, core: core, now: at),
        recentPosts: countSince(posts, core: core, since: at.subtract(const Duration(days: popularDays))),
      );
      _cache[key] = result;
      return result;
    } catch (e) {
      debugPrint('블로그 검색 실패 (${place.name}): $e');
      return null;
    }
  }

  /// [since] 이후에 쓴 글 중 가게 이름이 들어간 글 수
  static int countSince(
    List<(String, DateTime?)> posts, {
    required String core,
    required DateTime since,
  }) {
    var count = 0;
    for (final (text, date) in posts) {
      if (date == null || date.isBefore(since)) continue;
      final plain = text.replaceAll(RegExp(r'<[^>]+>'), '');
      if (PlaceInfoService.normalizeName(plain).contains(core)) count++;
    }
    return count;
  }

  /// (제목+미리보기, 작성일) 목록 중 가게 이름이 들어간 글이 최근 [recentMonths]개월 안에 있는지.
  /// 검색 결과에는 이름이 없는 엉뚱한 글도 섞여 있어서 이름이 들어간 글만 센다.
  static bool isRecent(
    List<(String, DateTime?)> posts, {
    required String core,
    required DateTime now,
  }) {
    final since = DateTime(now.year, now.month - recentMonths, now.day);
    for (final (text, date) in posts) {
      if (date == null || date.isBefore(since)) continue;
      final plain = text.replaceAll(RegExp(r'<[^>]+>'), '');
      if (PlaceInfoService.normalizeName(plain).contains(core)) return true;
    }
    return false;
  }
}
