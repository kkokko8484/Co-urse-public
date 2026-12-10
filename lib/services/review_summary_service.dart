import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/api_keys.dart';
import '../models/models.dart';
import 'gemini_service.dart';
import 'place_conditions.dart';
import 'sponsored_posts.dart';
import '../utils/kst.dart';

/// 블로그 글 하나 (카카오(다음) 블로그 검색 결과)
class BlogPost {
  final String title;
  final String contents; // 본문 앞부분 몇 줄
  final String url;
  final String blogName;
  final DateTime? date;

  const BlogPost({
    required this.title,
    required this.contents,
    required this.url,
    required this.blogName,
    required this.date,
  });

  /// 출처 카드 날짜 (예: 26.06.06)
  String get dateLabel => date == null
      ? ''
      : '${(date!.year % 100).toString().padLeft(2, '0')}.'
          '${date!.month.toString().padLeft(2, '0')}.'
          '${date!.day.toString().padLeft(2, '0')}';
}

/// 요약 한 줄: 칩 [아늑한 분위기 3] → "조용하고 테이블 간격이 넓대요" (윤쏘s 외 2명)
class ReviewPoint {
  final String topic;
  final String text;

  /// 칩에 쓰는 짧은 말 (예: 아늑한 분위기, 웨이팅 있음). AI가 안 줬으면 빈 문자열.
  final String keyword;

  /// 아쉬운 점이거나 사용자가 피하고 싶다고 한 주제면 true (주황 칩으로 표시)
  final bool caution;
  final List<BlogPost> sources;

  const ReviewPoint({
    required this.topic,
    required this.text,
    this.keyword = '',
    required this.caution,
    required this.sources,
  });

  /// 칩 글자: 키워드가 없으면 주제 이름
  String get label => keyword.isEmpty ? topic : keyword;

  /// 이 말을 한 서로 다른 블로거 수
  int get writerCount =>
      sources.map((p) => p.blogName.isEmpty ? p.url : p.blogName).toSet().length;
}

class ReviewSummary {
  /// 어떤 설문 답 기준으로 요약했는지 (예: 부모님과, 조용한, 웨이팅 피하기)
  final List<String> tags;
  final List<ReviewPoint> points;

  /// 요약에 쓴 글 전체 (출처 N건 전체보기)
  final List<BlogPost> sources;

  /// 피하고 싶다고 한 주제인데 후기에 언급이 없을 때 (예: 웨이팅에 대한 후기는 찾지 못했어요)
  final List<String> missingNotes;

  const ReviewSummary({
    required this.tags,
    required this.points,
    required this.sources,
    required this.missingNotes,
  });

  bool get isEmpty => points.isEmpty;
}

/// AI 맞춤 후기 요약 (docs/specs/ai_course.md 5번)
/// 1. 카카오 블로그 검색: "가게 이름 + 동네", "가게 이름 + 가장 중요한 주제"
/// 2. 거르기: 같은 가게인지, 최근 1년인지, 협찬·광고 표시가 있는지
/// 3. Gemini: 설문 답에 맞춘 주제만, 서로 다른 블로거 2명 이상이 말한 내용만, 근거 글 번호와 함께
/// 4. 코드 확인: 근거 글이 실제로 있고 블로거가 2명 이상인지. 아니면 그 문장은 버린다.
/// 걸러낸 글이 3개 미만이면 요약하지 않는다 (null).
///
/// 네이버 블로그는 NAVER API HUB로 옮겨 가서 나중에 추가한다.
class ReviewSummaryService {
  static final Map<String, ReviewSummary?> _cache = {};

  // 협찬·광고 표시는 [SponsoredPosts]에 있다 ('요즘 인기' 블로그 글 수에서도 같이 뺀다).
  // 검색 결과는 글 앞부분만 주고 표시는 보통 글 아래·이미지 배너에 있어서 일부만 걸러진다.
  // 그래서 [_honestWords]가 있는 글을 앞에 두고, AI에게도 홍보 글은 근거로 덜 쓰게 한다.

  /// 직접 사서 쓴 글이라는 표시 (협찬 아닐 가능성이 높아 앞에 둔다)
  static const _honestWords = ['내돈내산', '내 돈 내 산', '재방문', '또 방문', '자주 가는', '단골', '솔직후기', '솔직 후기'];

  /// 주제 → 블로그 검색에 붙일 말
  static const _topicQueries = {
    '웨이팅': '웨이팅',
    '붐빔': '웨이팅',
    '분위기': '분위기',
    '좌석': '좌석',
    '가격': '가격',
    '맛': '맛',
    '접근성': '주차',
    '아이': '아기의자',
    '반려동물': '애견동반',
    '예약': '예약',
    '사진': '포토존',
    '소요시간': '소요시간',
    // 2026-12-03 칸별 자리 조건으로 더한 주제
    '콘센트': '콘센트',
    '주차': '주차',
    '화장실': '화장실',
  };

  /// 칸별 자리 조건 → 먼저 볼 주제 (2026-12-03 설문 바꾸기 3단계: 분위기 대신)
  static const _conditionTopics = {
    '단체석': '좌석',
    '룸': '좌석',
    '넓은 자리': '좌석',
    '콘센트·카공': '콘센트',
    '디저트 맛집': '맛',
    '왁자지껄': '분위기',
    '조용한 바': '분위기',
    '주차': '주차',
    '매장 안 화장실': '화장실',
  };

  /// 공통 자리 조건(주차·매장 안 화장실)에서 온 주제. 주제 목록 맨 뒤에 둔다: 블로그를 이 말로 찾거나
  /// 요약을 이 얘기로 시작하지 않게 (2026-12-07 사용자 의견: 장소마다 AI 요약이 화장실 얘기만 나왔다)
  static const _minorTopics = {'주차', '화장실'};

  static const _avoidTopics = {
    '웨이팅이 긴 곳': '웨이팅',
    '시끄러운 곳': '분위기',
    '사람이 많은 곳': '붐빔',
    '너무 비싼 곳': '가격',
    '걷는 거리가 먼 곳': '접근성',
  };

  static const _avoidLabels = {
    '웨이팅이 긴 곳': '웨이팅 피하기',
    '시끄러운 곳': '소음 피하기',
    '사람이 많은 곳': '붐빔 피하기',
    '너무 비싼 곳': '비싼 곳 피하기',
    '걷는 거리가 먼 곳': '많이 걷기 싫음',
  };

  Future<ReviewSummary?> summarize(CourseStop stop, ReviewContext context) async {
    final ctx = await _withGroupAnswers(context);
    final key = '${stop.name}@${stop.x},${stop.y}|${ctx.signature}';
    if (_cache.containsKey(key)) return _cache[key];

    // 실패(검색·AI 오류, 시간 초과)는 저장하지 않고 화면에 알려서 다시 시도할 수 있게 한다.
    try {
      final focus = focusTopics(ctx, stop.category);
      final posts = await _collectPosts(stop, focus);
      debugPrint('후기 요약 (${stop.name}): 걸러낸 뒤 글 ${posts.length}개, 주제 $focus');
      final summary = posts.length < 3 ? null : await _summarize(stop, ctx, focus, posts);
      _cache[key] = summary;
      return summary;
    } catch (e) {
      debugPrint('후기 요약 실패 (${stop.name}): $e');
      rethrow;
    }
  }

  /// 모임 코스면 모두의 설문 답(피할 것, 자리 조건)을 합친다.
  Future<ReviewContext> _withGroupAnswers(ReviewContext ctx) async {
    final id = ctx.groupSessionId;
    if (id == null) return ctx;
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('group_preferences')
          .where('sessionId', isEqualTo: id)
          .get();
      final avoid = {...ctx.avoidFactors};
      final conditions = {...ctx.conditions};
      for (final doc in snapshot.docs) {
        final data = doc.data();
        avoid.addAll((data['avoidFactors'] as List? ?? const []).map((e) => e.toString()));
        conditions.addAll((data['conditions'] as List? ?? const []).map((e) => e.toString()));
      }
      return ReviewContext(
        withWhom: ctx.withWhom,
        situation: ctx.situation,
        conditions: conditions.toList(),
        priorities: ctx.priorities,
        avoidFactors: avoid.toList(),
        groupSessionId: id,
      );
    } catch (e) {
      debugPrint('모임 설문 불러오기 실패, 코스 정보만으로 요약: $e');
      return ctx;
    }
  }

  /// 상황 라벨에서 상황 이름만 (메모가 괄호로 붙어 있으면 괄호 앞). 예: "생일 (엄마)" → "생일", null → ""
  static String situationKind(String? label) => (label ?? '').split('(').first.trim();

  /// 설문 답으로 먼저 볼 주제를 정한다. 피하고 싶다고 한 주제가 가장 앞, 공통 조건(주차·화장실)은 가장 뒤.
  static List<String> focusTopics(ReviewContext ctx, String category) {
    final topics = <String>[];
    void add(String t) {
      if (!topics.contains(t)) topics.add(t);
    }

    for (final a in ctx.avoidFactors) {
      final t = _avoidTopics[a];
      if (t != null) add(t);
    }
    // 고른 자리 조건 (이 장소 칸의 조건과 식사·카페·술집 공통 조건). 공통 조건 주제는 맨 뒤에 붙인다 ([_minorTopics])
    final minor = <String>[];
    for (final label in PlaceConditions.labelsFor(ctx.conditions, category == '디저트' ? '카페' : category)) {
      final t = _conditionTopics[label];
      if (t == null) continue;
      if (_minorTopics.contains(t)) {
        minor.add(t);
      } else {
        add(t);
      }
    }
    for (final w in ctx.withWhom) {
      switch (w) {
        case '연인' || '소개팅':
          add('분위기');
          add('좌석');
        case '부모님':
          add('좌석');
          add('분위기');
        case '아이와 함께':
          add('아이');
        case '반려동물과':
          add('반려동물');
        case '친구' || '단체 모임' || '회사 동료':
          add('예약');
          add('좌석');
      }
    }
    // 2026-11-24 버그 점검: 상황에 메모가 붙어 와도("생일 (엄마)", "기타 (동호회 정모)") 괄호 앞 상황 이름으로 본다
    final situation = situationKind(ctx.situation);
    // 2026-12-03 상황 목록을 바꿔 축하할 날로 합쳤다 (예전에 저장한 일정은 생일·기념일·특별한 날 그대로 올 수 있다)
    if (['축하할 날', '기념일', '생일', '특별한 날'].contains(situation)) {
      add('분위기');
      add('예약');
      add('사진');
    }
    for (final p in ctx.priorities) {
      switch (p) {
        case '가성비':
          add('가격');
        case '맛집':
          add('맛');
        case '분위기':
          add('분위기');
        case '프라이버시':
          add('좌석');
        case '접근성':
          add('접근성');
        case '특별한 경험':
          add('사진');
      }
    }
    if (category == '카페' || category == '디저트') add('좌석');
    if (category == '활동') {
      add('소요시간');
      add('예약');
    }
    // 기본 주제
    for (final t in ['분위기', '웨이팅', '좌석', '추천']) {
      add(t);
    }
    minor.forEach(add);
    return topics;
  }

  /// 화면 위쪽 태그: 누구와, 칸 자리 조건(공통 조건인 주차·화장실은 태그로 쓰지 않는다), 피할 것 중 앞의 몇 개
  static List<String> _tags(ReviewContext ctx) => [
        ...ctx.withWhom.take(1).map((w) => w == '단체 모임' ? '모임' : w),
        if (ctx.situation != null && ctx.situation != '기타') ctx.situation!,
        ...ctx.conditions.where((v) => PlaceConditions.slotOf(v) != null).take(1).map(PlaceConditions.labelOf),
        ...ctx.avoidFactors.take(2).map((a) => _avoidLabels[a] ?? a),
      ];

  Future<List<BlogPost>> _collectPosts(CourseStop stop, List<String> focus) async {
    // 동네 이름 (주소의 동·로·길 앞 단어), 같은 이름 다른 지점 글을 줄이기 위해 함께 검색
    final address = stop.info.split(RegExp(r'[·•]')).map((s) => s.trim()).toList();
    final words = (address.length >= 2 ? address[1] : '').split(' ');
    final district = words.length > 1 ? words[1] : '';

    final topicWord = focus
        .map((t) => _topicQueries[t])
        .whereType<String>()
        .firstOrNull;

    final queries = [
      '${stop.name} $district'.trim(),
      if (topicWord != null) '${stop.name} $topicWord',
    ];

    final byUrl = <String, BlogPost>{};
    for (final q in queries) {
      for (final post in await _searchBlog(q)) {
        byUrl.putIfAbsent(post.url, () => post);
      }
    }

    String norm(String s) => s.replaceAll(RegExp(r'\s'), '').toLowerCase();
    final name = norm(stop.name);
    final firstWord = norm(stop.name.split(' ').first);
    final yearAgo = Kst.now().subtract(const Duration(days: 365));
    final halfYearAgo = Kst.now().subtract(const Duration(days: 183));

    // 그 가게에 대한 글: 제목에 이름이 있거나, 미리보기에 이름이 두 번 이상 (2026-11-25 사용 테스트 S14:
    // 다른 가게 후기에 "근처에 뚝섬미술관…"처럼 이름만 지나간 글이 섞였다)
    bool about(BlogPost p) {
      final title = norm(p.title);
      if (title.contains(name) || (firstWord.length >= 2 && title.contains(firstWord))) return true;
      final body = norm(p.contents);
      return name.allMatches(body).length >= 2 || (firstWord.length >= 2 && firstWord.allMatches(body).length >= 2);
    }

    var posts = byUrl.values.where((p) {
      final recent = p.date == null || p.date!.isAfter(yearAgo);
      final ad = SponsoredPosts.looksSponsored('${p.title} ${p.contents}');
      return about(p) && recent && !ad;
    }).toList();
    // 최근 6개월 글이 4개 이상이면 그 글만 쓴다 (끝난 전시·바뀐 메뉴 얘기가 요약에 섞이지 않게, S14)
    final fresh = posts.where((p) => p.date != null && p.date!.isAfter(halfYearAgo)).toList();
    if (fresh.length >= 4) posts = fresh;

    // 직접 사서 쓴 글(내돈내산·재방문) 먼저, 그다음 동네 이름이 들어간 글, 그다음 최신 순
    bool honest(BlogPost p) => _honestWords.any('${p.title} ${p.contents}'.contains);
    posts.sort((a, b) {
      final ah = honest(a) ? 0 : 1;
      final bh = honest(b) ? 0 : 1;
      if (ah != bh) return ah - bh;
      final ad = district.isNotEmpty && '${a.title}${a.contents}'.contains(district) ? 0 : 1;
      final bd = district.isNotEmpty && '${b.title}${b.contents}'.contains(district) ? 0 : 1;
      if (ad != bd) return ad - bd;
      return (b.date ?? DateTime(2000)).compareTo(a.date ?? DateTime(2000));
    });
    return posts.take(12).toList();
  }

  Future<List<BlogPost>> _searchBlog(String query) async {
    if (ApiKeys.kakaoRestApiKey.isEmpty) return [];
    final uri = Uri.parse('https://dapi.kakao.com/v2/search/blog').replace(
      queryParameters: {'query': query, 'size': '20', 'sort': 'accuracy'},
    );
    // 2026-11-24 버그 점검 H11: 시간 제한 (넘으면 예외로 부르는 쪽의 오류 처리를 탄다)
    final response = await http.get(
      uri,
      headers: {'Authorization': 'KakaoAK ${ApiKeys.kakaoRestApiKey}'},
    ).timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw Exception('Kakao blog search error: ${response.statusCode}');
    }

    final decoded = jsonDecode(response.body);
    final documents = decoded is Map<String, dynamic> ? decoded['documents'] : null;
    if (documents is! List) return [];

    String clean(String s) => s
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .trim();

    return [
      for (final d in documents.whereType<Map<String, dynamic>>())
        BlogPost(
          title: clean(d['title']?.toString() ?? ''),
          contents: clean(d['contents']?.toString() ?? ''),
          url: d['url']?.toString() ?? '',
          blogName: clean(d['blogname']?.toString() ?? ''),
          date: Kst.tryParse(d['datetime']?.toString()),
        ),
    ].where((p) => p.url.isNotEmpty).toList();
  }

  Future<ReviewSummary?> _summarize(
    CourseStop stop,
    ReviewContext ctx,
    List<String> focus,
    List<BlogPost> posts,
  ) async {
    final topics = focus.take(5).toList();
    final schema = Schema.object(properties: {
      'points': Schema.array(
        items: Schema.object(properties: {
          'topic': Schema.enumString(enumValues: topics),
          'keyword': Schema.string(description: '이 내용을 줄인 칩 글자, 8자 안팎 (예: 아늑한 분위기, 웨이팅 있음)'),
          'text': Schema.string(description: '전해 듣는 말투 한 문장, 30자 이내'),
          'caution': Schema.boolean(description: '아쉬운 점이면 true'),
          'sources': Schema.array(items: Schema.integer(), description: '근거 글 번호'),
        }),
      ),
    });

    final prompt = '''
"${stop.name}"(${stop.category})에 대한 블로그 후기들이야. 아래 사람의 약속에 도움이 되게 요약해 줘.

약속: ${[
      if (ctx.withWhom.isNotEmpty) '누구와 ${ctx.withWhom.join(', ')}',
      if (ctx.situation != null) '상황 ${ctx.situation}',
      if (ctx.conditions.isNotEmpty) '자리 조건 ${PlaceConditions.describeShown(ctx.conditions)}',
      if (ctx.avoidFactors.isNotEmpty) '피하고 싶은 것 ${ctx.avoidFactors.join(', ')}',
    ].join(' / ')}
볼 주제 (앞일수록 중요): ${topics.join(', ')}

후기:
${[for (var i = 0; i < posts.length; i++) '[${i + 1}] ${posts[i].blogName} / ${posts[i].dateLabel} / ${posts[i].title} / ${posts[i].contents}'].join('\n')}

규칙:
- 가게 소개(위치, 역사, 메뉴 이름 나열)는 쓰지 마. 이 약속에 갈지 말지 정하는 데 도움 되는 내용만.
- 서로 다른 글 2개 이상에서 나온 내용만 써. 근거 글 번호를 sources에 넣어.
- 협찬·광고라고 밝힌 글은 뺐지만, 글 앞부분만 보여서 협찬 글이 섞여 있을 수 있어.
  주소·전화·영업시간을 나열하고 칭찬만 하는 홍보 같은 글은 근거로 덜 믿고, "내돈내산"·"재방문"이라고 쓴 글과 아쉬운 점도 함께 쓴 글을 더 믿어.
  홍보 같은 글끼리만 같은 말을 하면 그 내용은 쓰지 마.
- 아쉬운 점(웨이팅, 좁음, 시끄러움 등)이 있으면 꼭 넣고 caution을 true로.
- 전시·팝업·계절 메뉴처럼 기간이 있는 내용은 최근 3개월 안의 글에서 나온 것만 써 (끝난 전시를 지금 얘기처럼 쓰지 마).
- text는 "~래요", "~라는 말이 많아요"처럼 전해 듣는 말투로, 30자 이내 한 문장. 가격 숫자와 영업시간은 쓰지 마.
- keyword는 text를 줄인 8자 안팎의 짧은 말 (예: "아늑한 분위기", "가성비 좋음", "웨이팅 있음", "좌석 좁음").
  화면에 칩으로 보여 주니 문장으로 쓰지 말고, 줄마다 서로 다르게.
- 최대 4줄. 근거가 부족한 주제는 빼.
''';

    final json = await GeminiService.generateJson(
      prompt,
      schema: schema,
      systemInstruction: '너는 블로그 후기를 사실대로 정리하는 도우미다. 후기에 없는 내용은 절대 지어내지 않는다.',
      // 글 10여 개를 읽고 요약해서 다른 AI 호출보다 오래 걸린다.
      timeout: const Duration(seconds: 25),
    );

    final avoidTopics = {
      for (final a in ctx.avoidFactors)
        if (_avoidTopics[a] != null) _avoidTopics[a]!,
    };

    final points = <ReviewPoint>[];
    for (final item in (json['points'] as List<dynamic>? ?? [])) {
      if (item is! Map<String, dynamic>) continue;
      final topic = item['topic']?.toString() ?? '';
      final text = item['text']?.toString().trim() ?? '';
      if (!topics.contains(topic) || text.isEmpty) continue;
      // 칩에 안 들어갈 만큼 길면 주제 이름으로 대신한다.
      final keyword = item['keyword']?.toString().trim() ?? '';

      // 근거 확인: 실제 있는 글, 서로 다른 블로거 2명 이상
      final sources = <BlogPost>[];
      for (final n in (item['sources'] as List<dynamic>? ?? [])) {
        final i = int.tryParse(n.toString()) ?? 0;
        if (i < 1 || i > posts.length) continue;
        final post = posts[i - 1];
        if (!sources.contains(post)) sources.add(post);
      }
      final writers = sources.map((p) => p.blogName.isEmpty ? p.url : p.blogName).toSet();
      if (writers.length < 2) continue;

      points.add(ReviewPoint(
        topic: topic,
        text: text,
        keyword: keyword.length > 12 ? '' : keyword,
        caution: item['caution'] == true || avoidTopics.contains(topic),
        sources: sources,
      ));
    }

    debugPrint(
      '후기 요약 (${stop.name}): AI 문장 ${(json['points'] as List<dynamic>? ?? []).length}개 중 '
      '근거 확인 통과 ${points.length}개',
    );

    // 중요한 주제 순서대로, 최대 4줄
    points.sort((a, b) => topics.indexOf(a.topic).compareTo(topics.indexOf(b.topic)));
    final shown = points.take(4).toList();
    if (shown.isEmpty) return null;

    final missing = [
      for (final t in avoidTopics)
        if (!shown.any((p) => p.topic == t))
          '${t == '붐빔' ? '붐비는 정도' : t}에 대한 후기는 찾지 못했어요',
    ];

    final used = <BlogPost>[];
    for (final p in shown) {
      for (final s in p.sources) {
        if (!used.contains(s)) used.add(s);
      }
    }

    return ReviewSummary(
      tags: _tags(ctx),
      points: shown,
      sources: used,
      missingNotes: missing,
    );
  }
}
