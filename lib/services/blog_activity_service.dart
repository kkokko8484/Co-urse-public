import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/api_keys.dart';
import 'kakao_local_service.dart';
import 'place_info_service.dart';
import 'reservation_hint.dart';
import 'sponsored_posts.dart';
import '../utils/kst.dart';

/// 블로그 검색 한 번(가게 하나)으로 알 수 있는 것
/// - recent: 최근 [BlogActivityService.recentMonths]개월 안에 가게 이름이 들어간 글이 있는지 (영업 중인지)
/// - recentPosts: 최근 [BlogActivityService.popularDays]일 글 수 (협찬 표시 글 제외, '요즘 인기' 점수)
/// - namedPosts / waitPosts: 최근 [BlogActivityService.recentMonths]개월 글 수와 그중 웨이팅·줄 서기 얘기가 나온 글 수
/// - reservePosts / mustPosts / noReservePosts: 그중 예약 얘기가 나온 글 수, 꼭 예약하라는 글 수,
///   예약 없이 갔다·예약을 안 받는다는 글 수 (2026-12-07 예약 권장 표시, [ReservationHint])
typedef BlogActivity = ({
  bool recent,
  int recentPosts,
  int namedPosts,
  int waitPosts,
  int reservePosts,
  int mustPosts,
  int noReservePosts,
});

/// 블로그 글로 가게가 아직 영업 중인지 확인한다. (docs/specs/ai_course.md 4번)
/// - Google에 없는 가게는 폐업 여부를 알 수 없어서, 최근 [recentMonths]개월 안에
///   가게 이름이 들어간 블로그 글이 있는지로 판단한다.
/// - 글 내용은 보여 주지 않고 '최근 글이 있는지'만 본다. 협찬 글이어도 그 가게가 열려 있다는 근거는 된다.
/// - 실패하면 null (모르면 빼지 않는다).
/// - 같은 검색으로 최근 [popularDays]일 안의 글 수도 센다. (후보를 좋은 순으로 모을 때 '요즘 인기' 점수)
///   이 글 수에서는 협찬·광고 표시가 보이는 글([SponsoredPosts])을 뺀다. 체험단 글로 인기가 부풀지 않게. (2026-11-24)
class BlogActivityService {
  static const String _url = 'https://dapi.kakao.com/v2/search/blog';
  static const int recentMonths = 12;
  static const int popularDays = 90;

  /// 요청 하나를 기다리는 최대 시간. 넘으면 실패로 보고 '모름'(null)으로 이어 간다. (2026-11-24 버그 점검 H11)
  static const Duration timeout = Duration(seconds: 10);

  /// 카카오 가게 id → 블로그로 알아본 것 (앱이 켜져 있는 동안만)
  static final Map<String, BlogActivity> _cache = {};

  Future<bool?> hasRecentPost(KakaoPlace place, {DateTime? now}) async =>
      (await activity(place, now: now))?.recent;

  /// 최근 [popularDays]일 안에 가게 이름이 들어간 블로그 글 수 (최대 50). 모르면 null.
  Future<int?> recentPostCount(KakaoPlace place, {DateTime? now}) async =>
      (await activity(place, now: now))?.recentPosts;

  Future<BlogActivity?> activity(KakaoPlace place, {DateTime? now}) async {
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
      }).timeout(timeout);
      if (response.statusCode != 200) {
        debugPrint('블로그 검색 실패 (${place.name}): ${response.statusCode}');
        return null;
      }

      final documents = (jsonDecode(response.body) as Map<String, dynamic>)['documents'];
      if (documents is! List) return null;

      final posts = [
        for (final d in documents.whereType<Map<String, dynamic>>())
          (
            // 제목과 미리보기를 [titleEnd]로 나눠 둔다 ([mentions]가 제목에 이름이 있는지 따로 본다)
            '${d['title'] ?? ''}$titleEnd${d['contents'] ?? ''}',
            Kst.tryParse(d['datetime']?.toString()),
          ),
      ];
      final at = now ?? Kst.now();
      final waits = waitMentions(posts, core: core, now: at);
      final reserves = reserveMentions(posts, core: core, now: at);
      final result = (
        recent: isRecent(posts, core: core, now: at),
        recentPosts: countSince(posts, core: core, since: at.subtract(const Duration(days: popularDays))),
        namedPosts: waits.named,
        waitPosts: waits.waits,
        reservePosts: reserves.reserves,
        mustPosts: reserves.musts,
        noReservePosts: reserves.negated,
      );
      _cache[key] = result;
      return result;
    } catch (e) {
      debugPrint('블로그 검색 실패 (${place.name}): $e');
      return null;
    }
  }

  /// 후기 근거: "가게 이름 + 조건"(예: "성수 숯불갈비 성동구 주차")으로 찾은 블로그 글 미리보기 중
  /// 가게 이름이 들어간 것만 최대 [max]개. AI 장소 찾기가 주차·단체석 같은 조건을 후기로 확인할 때 쓴다.
  /// 실패하면 빈 목록 (AI는 근거 없이는 조건을 단정하지 않는다).
  Future<List<String>> reviewSnippets(KakaoPlace place, List<String> keywords, {int max = 3}) async {
    if (ApiKeys.kakaoRestApiKey.isEmpty || keywords.isEmpty) return const [];
    final core = PlaceInfoService.coreName(place.name);
    if (core.isEmpty) return const [];

    final parts = place.addressName.split(' ');
    final region = parts.length >= 2 ? parts[1] : '';
    final query = [place.name, region, ...keywords.take(2)].where((s) => s.isNotEmpty).join(' ');
    try {
      final uri = Uri.parse(_url).replace(queryParameters: {'query': query, 'sort': 'accuracy', 'size': '10'});
      final response = await http
          .get(uri, headers: {'Authorization': 'KakaoAK ${ApiKeys.kakaoRestApiKey}'})
          .timeout(timeout);
      if (response.statusCode != 200) return const [];
      final documents = (jsonDecode(response.body) as Map<String, dynamic>)['documents'];
      if (documents is! List) return const [];
      return pickSnippets(
        // 가게 이름은 제목에만 있는 경우가 많아서 제목과 미리보기를 붙여서 본다.
        [for (final d in documents.whereType<Map<String, dynamic>>()) '${d['title'] ?? ''} / ${d['contents'] ?? ''}'],
        core: core,
        max: max,
      );
    } catch (e) {
      debugPrint('후기 검색 실패 (${place.name}): $e');
      return const [];
    }
  }

  /// 미리보기 글에서 태그·기호를 지우고, 가게 이름이 들어간 것만 120자로 잘라 [max]개
  static List<String> pickSnippets(List<String> texts, {required String core, int max = 3}) {
    final picked = <String>[];
    for (final text in texts) {
      final plain = text
          .replaceAll(RegExp(r'<[^>]+>'), '')
          .replaceAll('&quot;', '"')
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&#39;', "'")
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (plain.isEmpty || !PlaceInfoService.normalizeName(plain).contains(core)) continue;
      picked.add(plain.length > 120 ? '${plain.substring(0, 120)}…' : plain);
      if (picked.length >= max) break;
    }
    return picked;
  }

  /// 글 텍스트에서 제목과 미리보기를 나누는 표시 ([activity]가 붙인다)
  static const String titleEnd = '\u0001';

  /// 이 글이 그 가게에 대한 글인지 (2026-11-25 사용 테스트 S1).
  /// 제목에 가게 이름이 있으면 그 가게 글로 보고, 미리보기에만 있으면 두 번 이상 나올 때만 센다.
  /// (실측: 다른 가게 후기의 "도보 10분 안에 서울숲, 뚝섬미술관…"처럼 이름만 지나가는 글 때문에
  ///  폐업한 미술관이 '최근 블로그 글 있음 = 영업 중'으로 통과했다)
  /// 제목 구분이 없는 글(예전 형식·테스트)은 전체를 제목처럼 본다.
  static bool mentions(String text, String core) {
    final plain = text.replaceAll(RegExp(r'<[^>]+>'), '');
    final cut = plain.indexOf(titleEnd);
    if (cut < 0) return PlaceInfoService.normalizeName(plain).contains(core);
    if (PlaceInfoService.normalizeName(plain.substring(0, cut)).contains(core)) return true;
    final body = PlaceInfoService.normalizeName(plain.substring(cut + 1));
    return core.allMatches(body).length >= 2;
  }

  /// [since] 이후에 쓴 글 중 그 가게에 대한 글 수([mentions]). 협찬·광고 표시가 보이는 글은 세지 않는다.
  static int countSince(
    List<(String, DateTime?)> posts, {
    required String core,
    required DateTime since,
  }) {
    var count = 0;
    for (final (text, date) in posts) {
      if (date == null || date.isBefore(since)) continue;
      final plain = text.replaceAll(RegExp(r'<[^>]+>'), '');
      if (SponsoredPosts.looksSponsored(plain)) continue;
      if (mentions(plain, core)) count++;
    }
    return count;
  }

  /// 웨이팅·줄 서기를 말하는 표현
  static const _waitWords = [
    '웨이팅', '줄 서', '줄서', '오픈런', '번호표', '대기 시간', '대기시간', '대기줄', '대기 줄',
    '대기번호', '대기 번호', '캐치테이블', '테이블링', '기다렸', '기다려야',
  ];

  /// 기다리지 않았다는 표현 ("웨이팅 없이", "웨이팅이 없었어요", "바로 입장")
  static final _noWait = RegExp(r'(웨이팅|대기|줄)(이|은|는|도)?\s*(거의\s*)?(없|안\s*하|안\s*했|X|x|0분)|바로\s*(입장|앉)|기다림\s*없|안\s*기다');

  /// 최근 [recentMonths]개월 안에 가게 이름이 들어간 글 수(named)와, 그중 웨이팅·줄 서기 얘기가 나온 글 수(waits).
  /// 기다리지 않았다는 글은 세지 않는다. 검색 결과는 글 앞부분(미리보기)만 줘서 실제보다 적게 센다.
  static ({int named, int waits}) waitMentions(
    List<(String, DateTime?)> posts, {
    required String core,
    required DateTime now,
  }) {
    final since = DateTime(now.year, now.month - recentMonths, now.day);
    var named = 0;
    var waits = 0;
    for (final (text, date) in posts) {
      if (date == null || date.isBefore(since)) continue;
      final plain = text.replaceAll(RegExp(r'<[^>]+>'), '');
      if (!mentions(plain, core)) continue;
      named++;
      if (_noWait.hasMatch(plain)) continue;
      if (_waitWords.any(plain.contains)) waits++;
    }
    return (named: named, waits: waits);
  }

  /// 최근 [recentMonths]개월 안에 가게 이름이 들어간 글 중 예약 얘기가 나온 글 수(reserves: 꼭 해야 한다 + 했다·할 수 있다),
  /// 꼭 예약하라는 글 수(musts), 예약 없이 갔다·예약을 안 받는다는 글 수(negated). 판단은 [ReservationHint.classify].
  static ({int reserves, int musts, int negated}) reserveMentions(
    List<(String, DateTime?)> posts, {
    required String core,
    required DateTime now,
  }) {
    final since = DateTime(now.year, now.month - recentMonths, now.day);
    var reserves = 0;
    var musts = 0;
    var negated = 0;
    for (final (text, date) in posts) {
      if (date == null || date.isBefore(since)) continue;
      final plain = text.replaceAll(RegExp(r'<[^>]+>'), '');
      if (!mentions(plain, core)) continue;
      switch (ReservationHint.classify(plain.replaceAll(titleEnd, ' '))) {
        case ReserveMention.strong:
          reserves++;
          musts++;
        case ReserveMention.soft:
          reserves++;
        case ReserveMention.negated:
          negated++;
        case ReserveMention.none:
          break;
      }
    }
    return (reserves: reserves, musts: musts, negated: negated);
  }

  /// 가게의 예약 표시 (2026-12-07). 블로그를 못 봤어도([activity]가 null) 예약제 업종(방탈출·공방 등)은 알 수 있다.
  static ReservationHint? reservationOf(KakaoPlace place, BlogActivity? activity) => ReservationHint.judge(
        name: place.name,
        category: place.categoryName,
        named: activity?.namedPosts ?? 0,
        reserves: activity?.reservePosts ?? 0,
        musts: activity?.mustPosts ?? 0,
        negated: activity?.noReservePosts ?? 0,
      );

  /// 웨이팅이 긴 곳으로 볼지: 웨이팅 얘기가 나온 글이 4개 이상이거나, 3개 이상이면서 이름이 들어간 글의 1/3 이상.
  /// 실측 (2026-11-24, 최근 1년 미리보기): 줄 서기로 유명한 곳 4~14개(런던베이글뮤지엄 14/38, 조조칼국수 성수 10/38,
  /// 다운타우너 한남 4/43), 평범한 곳 0~2개(커피 리브레 연남 0/46, 카멜커피 성수 2/38).
  static bool looksBusy(BlogActivity? activity) =>
      activity != null &&
      (activity.waitPosts >= 4 || (activity.waitPosts >= 3 && activity.waitPosts * 3 >= activity.namedPosts));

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
      if (mentions(text, core)) return true;
    }
    return false;
  }
}
