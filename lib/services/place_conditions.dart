import 'dart:convert';
import 'dart:math' as math;

import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/api_keys.dart';
import 'cafe_seating.dart';
import 'chain_store.dart';
import 'gemini_service.dart';
import 'kakao_hours_service.dart';
import 'kakao_local_service.dart';
import 'place_info_service.dart';

/// 칸별 자리 조건 — 2026-12-03 설문 바꾸기 3단계 (12/02 팀 회의, reports/설문 바꾸기 회의 분석 2026-12-03.md 6·8장)
///
/// 예전 '분위기'(하나만, 모든 칸 공통)를 없애고, 칸마다 구체적인 조건을 하나씩 고른다 (안 골라도 된다).
/// - 식사: 단체석 / 룸 / 왁자지껄
/// - 카페: 콘센트·카공 / 넓은 자리 / 디저트 맛집
/// - 술집: 조용한 바 / 왁자지껄 / 단체석
/// - 공통(여러 개): 주차 / 매장 안 화장실
/// - 활동 칸은 묻지 않는다 (회의 결정).
///
/// 판단은 두 가지다.
/// - **후기로**: 단체석·룸·콘센트·카공·넓은 자리·주차·화장실. "가게 이름 + 구 + 조건어"로 카카오 블로그를 찾아
///   제목에 가게 이름이 있는 글(모음·일기 글 제외)만 근거로 쓴다. 12/03 실측(서울 역 8곳 카페·식당 80곳, 글 약 90개 직접 읽음)에서
///   고친 '된다/안 된다' 표현 목록을 그대로 옮겼다 (analysis/survey_conditions/scripts/conditions.mjs).
///   넓은 자리·매장 안 화장실은 표현으로는 절반쯤만 맞아서(실측 8.2) AI가 후기 조각을 읽고 판단한다 ([aiRead]).
///   AI가 옮긴 근거 말이 조각에 정말 있을 때만 믿고, AI가 실패하면 표현으로 판단한다. 화장실은 AI가 모른다·엇갈린다고
///   하면 표현의 된다·안 된다를 쓴다 ([combine]). 실제 글 시험은 보고서 8.7.
/// - **업종으로**: 왁자지껄·조용한 바·디저트 맛집. 후기로는 못 가른다 (조용 70~88%·왁자지껄은 반대 뜻으로도 많이 씀).
///
/// 조건은 후보를 빼지 않고 순서만 바꾼다 (맞는 곳 → 모르는 곳 → 안 된다는 곳). 근거는 '확인한 정보' 줄에 넣어
/// AI·모임 만족도·화면이 같은 말을 본다.
class PlaceConditions {
  PlaceConditions._();

  /// 기본 편의 조건 (2026-12-07 규칙 다시 짜기, 사용자 "화장실 이런 건 요즘 세상에 당연한 건데 우선순위로 잡아서 문제"):
  /// 있는 게 당연해서 후기에 잘 안 나온다. 그래서 '없다는 후기'가 있는 곳만 뒤로 보내고, '있다는 후기'로 앞에 세우지 않는다
  /// ([softBonus]를 주지 않는다). 근거는 확인한 정보 줄에는 그대로 붙는다.
  static const Set<String> basic = {'매장 안 화장실'};

  /// '있으면 좋은 것'을 채운 곳의 점수 가산 비율 (2026-12-07 규칙 다시 짜기).
  /// 앱이 '확실히 낫다'로 쓰는 값(TransportRules.farMustBeatNearBy, 15%)과 같다:
  /// 조건을 채우지 못한 곳이 점수로 15% 넘게 낫지 않으면 채운 곳이 앞에 선다. 여러 개를 채워도 한 번만 준다.
  static const double softBonus = 0.15;

  /// 칸마다 하나만 고르는 조건
  /// 2026-12-10 사용자 요청 "카카오맵 키워드 그대로": 카카오맵 장소 화면의 분위기·좌석 키워드를 더했다 ([kakaoOnly]).
  /// 칩에는 카카오맵 말로 보여 준다 ([shown]: 룸 → 프라이빗룸, 왁자지껄 → 활기찬 등). 저장 값은 예전 이름 그대로.
  static const Map<String, List<String>> bySlot = {
    '식사': ['단체석', '룸', '왁자지껄', '아늑한', '고급스러운', '조용한'],
    '카페': ['콘센트·카공', '넓은 자리', '디저트 맛집', '아늑한', '감성적인', '조용한', '테라스'],
    '술집': ['조용한 바', '왁자지껄', '단체석', '감성적인', '루프탑'],
  };

  /// 모든 칸에 같이 보는 조건 (여러 개 고를 수 있다)
  static const List<String> common = ['주차', '매장 안 화장실', '반려견동반', '예약가능'];

  /// 카카오맵 키워드로만 보는 조건 (블로그 후기·업종으로는 보지 않는다). 카카오맵에 적혀 있으면 맞는 곳, 없으면 모름
  static const Set<String> kakaoOnly = {'아늑한', '고급스러운', '조용한', '감성적인', '테라스', '루프탑', '반려견동반', '예약가능'};

  /// 칩·안내에 보이는 말 (카카오맵 장소 화면의 말, 2026-12-10)
  static String shown(String label) => const {
        '룸': '프라이빗룸',
        '왁자지껄': '활기찬',
        '콘센트·카공': '카공',
        '넓은 자리': '넓은 공간감',
        '조용한 바': '조용한',
        '디저트 맛집': '디저트',
      }[label] ?? label;

  /// 카카오맵 '함께 간 사람'·'많이 가는 때'(방문 목적)가 이번 약속과 맞는지 (2026-12-10).
  /// 누구와·상황을 카카오맵 말로 옮겨 본다. 맞으면 '있으면 좋은 것'처럼 점수에 [softBonus]를 준다 (빼지는 않는다)
  static bool kakaoFitsCompany(KakaoPlaceHours k, {required List<String> withWhom, required String situation}) {
    const companion = {
      '연인': ['연인'],
      '소개팅': ['연인'],
      '가족': ['가족'],
      '부모님': ['가족'],
      '아이와 함께': ['가족', '어린이'],
      // 친구·지인은 카카오 가게 86%에 붙어 있어 가르지 못한다 → 함께 간 사람으로는 보지 않는다 (2026-12-10 404곳 실측)
      '회사 동료': ['직장', '비즈니스'],
      '비즈니스 미팅': ['비즈니스'],
      '혼자': ['혼밥', '혼술'],
    };
    const purpose = {
      '연인': ['데이트', '기념일'],
      '소개팅': ['소개팅', '데이트'],
      '가족': ['가족'],
      '부모님': ['가족', '상견례'],
      '아이와 함께': ['가족', '아이'],
      '친구': ['수다', '친목'],
      '단체 모임': ['단체 모임', '친목', '연말모임'],
      '회사 동료': ['회식', '단체 모임'],
      '비즈니스 미팅': ['비즈니스'],
      '혼자': ['혼밥', '혼술', '카공'],
      '반려동물과': ['반려'],
    };
    const bySituation = {
      '축하할 날': ['기념일'],
      '오랜만의 만남': ['수다', '조용한 대화'],
      '여유롭게 쉬기': ['휴식', '힐링', '조용한 대화'],
    };
    bool has(List<String> list, List<String>? words) => words != null && list.any((v) => words.any(v.contains));
    // 가족은 82% 가게에 붙어 있지만 가장 많은 첫째인 곳은 10% → 가족은 첫째일 때만 본다 (2026-12-10 404곳 실측)
    bool companionFits(List<String> words) =>
        has(k.companions.take(1).toList(), words) ||
        has(k.companions, [for (final w in words) if (w != '가족') w]);
    for (final w in withWhom) {
      final words = companion[w];
      if ((words != null && companionFits(words)) || has(k.purposes, purpose[w])) return true;
    }
    return has(k.purposes, bySituation[situation]);
  }

  /// 카카오맵 장소 정보에 이 조건이 적혀 있는지 (분위기·방문 목적·좌석·시설 아이콘·안내). 모르면 null
  /// 카카오맵 분위기·태그에서 같은 뜻으로 보는 말 (2026-12-10). 카카오는 가게마다 다른 말을 써서
  /// ('편안한'·'따뜻한'·'아담한' 등) 한 낱말만 보면 맞는 가게 대부분을 놓친다
  static const Map<String, List<String>> moodWords = {
    // 노포·정겨운은 오래된·정감 있는 곳이라 시끄러움과는 달라서 넣지 않는다 (2026-12-10 점검)
    '활기찬': ['활기찬', '시끌벅적', '왁자지껄', '북적', '힙한'],
    '조용한': ['조용한', '차분한', '여유로운', '한적한'],
    '아늑한': ['아늑한', '아담한', '따뜻한', '포근한'],
    '고급스러운': ['고급스러운', '세련된', '럭셔리', '파인다이닝'],
    '감성적인': ['감성', '감각적인', '빈티지', '갤러리', '레트로', '유럽풍'],
  };

  static ConditionVerdict? kakaoVerdict(String label, KakaoPlaceHours k) {
    // 분위기 칸이 비었거나 다른 말을 쓴 가게도 많아서 태그(#감성카페 등)도 같이 본다 (2026-12-10 성수 쓰윗: 분위기엔 없고 태그에 감성카페)
    bool mood(List<String> words) => [...k.moods, ...k.tags].any((m) => words.any(m.contains));
    bool purpose(List<String> words) => k.purposes.any((m) => words.any(m.contains));
    bool seat(String word) => k.seats.any((s) => s.contains(word));
    bool icon(String word) => k.icons.any((s) => s.replaceAll(' ', '').contains(word));
    final yes = switch (label) {
      '단체석' => k.groupSeats || purpose(const ['단체 모임', '단체 회식']),
      '룸' => seat('프라이빗룸') || mood(const ['프라이빗']),
      // 비슷한 말도 같이 본다 (2026-12-10 404곳 실측: 활기찬 18→76곳, 감성 67→108곳, 고급 53→71곳)
      '왁자지껄' => mood(moodWords['활기찬']!),
      '콘센트·카공' => purpose(const ['카공']),
      '넓은 자리' => k.spacious,
      '디저트 맛집' => purpose(const ['디저트', '빵지순례']),
      '조용한 바' || '조용한' => mood(moodWords['조용한']!),
      '아늑한' => mood(moodWords['아늑한']!),
      '고급스러운' => mood(moodWords['고급스러운']!),
      '감성적인' => mood(moodWords['감성적인']!),
      '테라스' => seat('테라스'),
      '루프탑' => seat('루프탑'),
      '반려견동반' => k.petOk == true,
      '예약가능' => icon('예약가능'),
      '주차' => k.parkingOk == true,
      '매장 안 화장실' => k.toiletInside,
      _ => false,
    };
    if (yes) return ConditionVerdict.yes;
    if (label == '주차' && k.parkingOk == false) return ConditionVerdict.no;
    if (label == '반려견동반' && k.petOk == false) return ConditionVerdict.no;
    return null;
  }

  /// 공통 조건을 보는 칸 (활동은 공원·거리처럼 가게가 아닌 곳이 많아서 보지 않는다)
  static const Set<String> commonSlots = {'식사', '카페', '술집'};

  /// 칩 아래 한 줄 설명
  static const Map<String, String> descriptions = {
    '단체석': '여럿이 앉을 자리가 있다는 후기가 있는 곳',
    '룸': '룸·별실이 있다는 후기가 있는 곳',
    '왁자지껄': '편하게 떠들 수 있는 곳 (식사는 고깃집·곱창, 술집은 호프·포차)',
    '콘센트·카공': '콘센트가 있고 오래 앉아 있기 좋다는 후기가 있는 곳',
    '넓은 자리': '넓고 자리가 많다는 후기가 있는 곳',
    '디저트 맛집': '케이크·빵이 맛있는 디저트 카페·베이커리',
    '조용한 바': '와인바·칵테일바처럼 조용히 이야기하기 좋은 곳',
    '주차': '주차된다는 후기가 있는 곳을 먼저 찾아요',
    '매장 안 화장실': '화장실이 매장 안에 있다는 후기가 있는 곳 (건물 공용 화장실이 아닌 곳)',
    '아늑한': '카카오맵 분위기에 아늑한·아담한·따뜻한이 있는 곳',
    '고급스러운': '카카오맵 분위기에 고급스러운·세련된이 있는 곳',
    '조용한': '카카오맵 분위기에 조용한·차분한·여유로운이 있는 곳',
    '감성적인': '카카오맵 분위기에 감성·빈티지·레트로가 있는 곳',
    '테라스': '카카오맵 좌석에 테라스가 있는 곳',
    '루프탑': '카카오맵 좌석에 루프탑이 있는 곳',
    '반려견동반': '카카오맵에 반려견 동반이 된다고 적힌 곳',
    '예약가능': '카카오맵에 예약 가능이라고 적힌 곳',
  };

  /// 저장 값: 칸 조건은 '칸:조건'(예: '식사:단체석'), 공통 조건은 이름 그대로('주차')
  static String key(String slot, String label) => '$slot:$label';

  /// 저장 값의 칸 (공통 조건이면 null)
  static String? slotOf(String value) {
    final i = value.indexOf(':');
    return i < 0 ? null : value.substring(0, i);
  }

  /// 저장 값의 조건 이름
  static String labelOf(String value) {
    final i = value.indexOf(':');
    return i < 0 ? value : value.substring(i + 1);
  }

  /// 아는 값만, 칸마다 하나만, 겹치지 않게 (저장된 값·모임 응답을 읽을 때)
  static List<String> sanitize(Iterable<String> values) {
    final out = <String>[];
    final slots = <String>{};
    for (final v in values) {
      final slot = slotOf(v);
      final ok = slot == null
          ? common.contains(v)
          : (bySlot[slot]?.contains(labelOf(v)) ?? false) && slots.add(slot);
      if (ok && !out.contains(v)) out.add(v);
    }
    return out;
  }

  /// 이 칸에서 고른 조건 (없으면 null)
  static String? forSlot(List<String> conditions, String slot) {
    for (final v in conditions) {
      if (slotOf(v) == slot) return labelOf(v);
    }
    return null;
  }

  /// 고른 공통 조건
  static List<String> commonOf(List<String> conditions) =>
      [for (final v in conditions) if (slotOf(v) == null && common.contains(v)) v];

  /// 이 칸에서 볼 조건 (칸 조건 + 공통 조건)
  static List<String> labelsFor(List<String> conditions, String slot) => [
        if (forSlot(conditions, slot) case final label?) label,
        if (commonSlots.contains(slot)) ...commonOf(conditions),
      ];

  /// 혼자일 때 쓰지 않는 조건: 여럿이 앉을 자리라서 혼자면 앞뒤가 안 맞는다
  /// (2026-12-07 사용자 의견: 혼자 코스의 식사 이유가 "단체석이 있어 혼자 편하게 식사하기 좋은 곳")
  static const Set<String> notForSolo = {'단체석'};

  /// [withWhom](누구와)에 맞지 않는 조건을 뺀 것 (혼자면 단체석). 저장 값은 그대로 두고 엔진·AI·설문 칩에서만 쓴다.
  static List<String> forCompanions(Iterable<String> conditions, List<String> withWhom) => [
        for (final v in conditions)
          if (!(withWhom.contains('혼자') && notForSolo.contains(labelOf(v)))) v,
      ];

  /// 화면에 쓰는 짧은 글: 칩과 같은 카카오맵 말 (예: "식사 프라이빗룸, 카페 카공, 주차", 2026-12-10)
  static String describeShown(List<String> conditions) => [
        for (final v in conditions) slotOf(v) == null ? shown(v) : '${slotOf(v)} ${shown(labelOf(v))}',
      ].join(', ');

  /// 화면·AI에 쓰는 짧은 글 (예: "식사 단체석, 카페 콘센트·카공, 주차")
  static String describe(List<String> conditions) => [
        for (final v in conditions) slotOf(v) == null ? v : '${slotOf(v)} ${labelOf(v)}',
      ].join(', ');

  // ───────────────────────── 업종으로 가르는 조건 ─────────────────────────

  static const _livelyMeal = ['육류', '고기', '곱창', '막창', '양꼬치', '닭갈비', '족발', '보쌈', '조개', '치킨', '호프'];
  static const _livelyBar = ['호프', '포장마차', '포차', '요리주점', '맥주', '치킨'];
  static const _quietBar = ['와인', '칵테일', '위스키', '바(BAR)', '재즈바', '라운지'];

  /// 업종으로 가르는 조건이면 맞는지(true/false), 후기로 보는 조건이면 null.
  static bool? fitsByCategory(String slot, String label, String categoryName, {String name = ''}) {
    final text = '$categoryName $name';
    return switch ((slot, label)) {
      ('식사', '왁자지껄') => _livelyMeal.any(text.contains),
      ('술집', '왁자지껄') => _livelyBar.any(text.contains),
      ('술집', '조용한 바') => _quietBar.any(text.contains) || categoryName.split('>').last.trim().endsWith('바'),
      ('카페', '디저트 맛집') => isDessertCategory(categoryName),
      _ => null,
    };
  }

  /// 디저트·베이커리 가게인지 (카카오 분류: "음식점 > 카페 > 디저트카페", "음식점 > 간식 > 제과,베이커리" 등)
  static bool isDessertCategory(String categoryName) =>
      const ['디저트', '베이커리', '제과', '케이크', '도넛', '아이스크림', '빙수', '와플'].any(categoryName.contains);

  /// 조건에 맞는 곳을 더 찾을 검색어 (그 종류가 후보에 적게 나오는 조건만)
  /// [hasFood]: 식사 칸에 고른 음식이 있는지 (있으면 그 음식으로 찾고 고깃집을 더 찾지 않는다)
  static List<String> extraQueries(String slot, String label, {bool hasFood = false}) => switch ((slot, label)) {
        ('카페', '디저트 맛집') => const ['디저트카페', '베이커리'],
        ('카페', '넓은 자리') => const ['대형카페'],
        ('술집', '조용한 바') => const ['와인바', '칵테일바'],
        ('술집', '왁자지껄') => const ['호프', '포차'],
        ('식사', '왁자지껄') when !hasFood => const ['고깃집', '곱창'],
        _ => const [],
      };

  // ───────────────────────── 후기로 가르는 조건 ─────────────────────────

  /// 이 조건을 후기로 확인하는지
  static bool byReview(String label) => _specs.containsKey(label);

  /// 블로그 검색에 붙이는 말
  static String? queryWord(String label) => _queryWords[label];

  static const Map<String, String> _queryWords = {
    '단체석': '단체석',
    '룸': '룸',
    '콘센트·카공': '콘센트',
    '넓은 자리': '넓은',
    '주차': '주차',
    '매장 안 화장실': '화장실',
  };

  /// 확인한 정보 줄에 넣는 말 (된다 / 안 된다 / 엇갈림)
  static const Map<String, (String, String)> _phrases = {
    '단체석': ('단체석 있다는 후기', '단체석 없다는 후기'),
    '룸': ('룸 있다는 후기', '룸 없다는 후기'),
    '콘센트·카공': ('콘센트·카공 좋다는 후기', '콘센트·카공 어렵다는 후기'),
    '넓은 자리': ('넓다는 후기', '좁다는 후기'),
    '주차': ('주차 된다는 후기', '주차 안 된다는 후기'),
    // 2026-12-03: 깨끗한지가 아니라 매장 안인지를 본다 (AI가 읽기로 하면서 바꿈)
    '매장 안 화장실': ('매장 안 화장실이라는 후기', '화장실이 매장 밖이라는 후기'),
    // 카카오맵 키워드로만 보는 조건 (2026-12-10)
    '아늑한': ('카카오맵 분위기 아늑한', '카카오맵 분위기 아늑하지 않음'),
    '고급스러운': ('카카오맵 분위기 고급스러운', '카카오맵 분위기 고급스럽지 않음'),
    '조용한': ('카카오맵 분위기 조용한', '카카오맵 분위기 조용하지 않음'),
    '감성적인': ('카카오맵 분위기 감성적인', '카카오맵 분위기 감성적이지 않음'),
    '테라스': ('카카오맵 좌석 테라스', '테라스 없음'),
    '루프탑': ('카카오맵 좌석 루프탑', '루프탑 없음'),
    '반려견동반': ('카카오맵 반려견 동반 가능', '반려견 동반 안 됨'),
    '예약가능': ('카카오맵 예약 가능', '예약 안 됨'),
  };

  static String yesPhrase(String label) => _phrases[label]?.$1 ?? '$label 후기 있음';
  static String noPhrase(String label) => _phrases[label]?.$2 ?? '$label 안 된다는 후기';
  static String mixedPhrase(String label) => '$label 후기 엇갈림';

  /// 쇼룸·티룸처럼 '룸'이 들어가지만 룸(별실)이 아닌 말
  static final _roomNoise = RegExp(
      r'쇼룸|티룸|룸카페|파우더룸|룸서비스|드레스룸|베드룸|룸메이트|룸메|게임룸|키즈룸|스터디룸|레스트룸|노래룸|룸살롱|포엣룸|룸미러|머쉬룸|머시룸');

  /// 모음·일기 글 제목 (조건 근거로 쓰지 않는다)
  static final listTitle = RegExp(r'\d+\s*(곳|군데|개)|best|베스트|모음|총정리|리스트|top\s*\d+|코스|투어|일상|위클리|일기|주간|기록|vlog',
      caseSensitive: false);

  static final Map<String, List<_Spec>> _specs = {
    '콘센트·카공': [
      _Spec(
        hit: RegExp(r'콘센트|충전'),
        pos: RegExp(
            r'콘센트\s*(가|도|이|는)?\s*((은근|꽤|정말|진짜|생각보다|제법|곳곳에|자리마다|좌석마다)\s*)?(많|있|넉넉|곳곳|마련|제공|잘\s*(되어|돼|갖춰|구비)|준비|구비)|(자리|좌석|테이블)\s*(마다|에|에도|밑에|아래|옆에)\s*콘센트|콘센트\s*(좌석|자리)|충전\s*(가능|하기)'),
        neg: RegExp(
            r'콘센트\s*(가|는|도|이)?\s*(없|부족|거의\s*없|별로\s*없|안\s*보|찾기\s*(힘|어려)|x|X)|콘센트\s*(가|이)?\s*있는\s*(자리|좌석)\s*(은|는|이)?\s*(몇\s*(개|자리|군데)|많지\s*않|적|별로|한정)|충전\s*(이|은)?\s*(안|불가)'),
      ),
      _Spec(
        hit: RegExp(r'카공|공부|노트북|작업하기|작업\s*공간|스터디'),
        pos: RegExp(r'(카공|공부|작업|노트북)\s*(하기|작업하기)?\s*(에)?\s*(좋|딱|가능|추천|편)|카공\s*(카페|맛집|성지|추천)|카공족'),
        neg: RegExp(
            r'(카공|노트북|공부)\s*(은|는|이|도)?\s*(불가|금지|안\s*(돼|됨|되)|어렵|힘들|비추|자제|x|X|×)|노트북\s*(사용|이용)\s*(은|이)?\s*(금지|불가|자제|제한)|노\s*(스터디|카공)\s*존?|이용\s*시간\s*(은|이)?\s*(제한|\d+\s*시간)'),
      ),
    ],
    '넓은 자리': [
      _Spec(
        hit: RegExp(
            r'넓|널찍|대형\s*카페|좌석\s*(이|도|수가)?\s*(많|넉넉)|자리\s*(가|도)?\s*(많|넉넉)|층고|아담|협소|(매장|내부|공간|가게|실내|자리|좌석)\s*(이|은|는|도|가)?\s*(조금|좀|약간|살짝|다소|꽤)?\s*좁'),
        pos: RegExp(
            r'(매장|내부|공간|가게|카페|실내|홀|규모|평수)\s*(이|은|는|도|가)?\s*((꽤|정말|진짜|생각보다|제법|엄청|굉장히|아주|무척|되게|상당히|매우|은근|나름)\s*){0,2}(넓|널찍|크고|커서|큰\s*편)|넓은\s*(카페|매장|공간|편|규모|내부|실내)|널찍|대형\s*카페|좌석\s*(이|도|수가)?\s*(많|넉넉)|자리\s*(가|도)?\s*(많|넉넉)'),
        // 2026-12-07 '넓은 편은 아니', '넓다고 하기는 어렵' 추가 (바뀐 설문 반영 확인 G3: "엄청나게 넓은 편은 아니지만"을
        // '넓은 편'으로 읽어 넓다는 후기로 붙였다)
        neg: RegExp(
            r'협소|아담|작은\s*(카페|가게|매장|공간)|넓(진|지는|지)\s*않|넓은\s*편(은|이)?\s*아니|넓다고\s*(하기|말하기)?\s*(는|엔|에는)?\s*(어렵|힘들|할\s*수는?\s*없)|(매장|내부|공간|가게|실내|자리|좌석)\s*(이|은|는|도|가)?\s*(조금|좀|약간|살짝|다소|꽤)?\s*좁|좌석\s*(이|은)?\s*(적|부족|많지\s*않)|테이블\s*(이|은)?\s*(적|몇\s*개)'),
      ),
    ],
    '단체석': [
      _Spec(
        hit: RegExp(r'단체석|단체\s*(손님|예약|모임|회식|가능|룸|석)|회식|모임\s*(하기|장소)|여럿이|대가족'),
        pos: RegExp(
            r'단체석\s*(이|도)?\s*(있|완비|가능|마련|많)|단체\s*(손님|예약|모임|회식)\s*(도|이)?\s*(가능|좋|ok|OK)|회식\s*(장소|하기)\s*(로)?\s*(좋|딱|추천)|주차와\s*단체석'),
        neg: RegExp(r'단체\s*(는|손님은|석은)?\s*(불가|어렵|안\s*(돼|됨|받)|받지)|단체석\s*(은|이|도)?\s*(많이\s*|따로\s*|별도로\s*)?없|나눠서\s*입장'),
      ),
    ],
    '룸': [
      _Spec(
        hit: RegExp(r'프라이빗|별실|룸|방\s*(이|으로)\s*(따로|있)|독립된\s*공간'),
        pos: RegExp(
            r'(프라이빗|단체|개별|독립)\s*(한\s*)?룸|별실|룸\s*(이|도|까지)?\s*(있|따로|마련|완비|갖춘)|룸\s*(예약|식|으로|자리|좌석|에서|공간)|방\s*(이|으로)\s*(따로|있)|독립된\s*공간'),
        neg: RegExp(r'룸\s*(은|이|도)?\s*(따로\s*|별도로\s*)?(없|예약\s*(이)?\s*(마감|어렵))'),
        clean: _roomNoise,
      ),
    ],
    '주차': [
      _Spec(
        hit: RegExp(r'주차|발렛|발레'),
        pos: RegExp(
            r'주차\s*(정보)?\s*[:：]?\s*((당연히|모두|편하게|무료로)\s*)?(가능|무료)|주차\s*(장|공간)\s*(이|도|까지)?\s*(있|완비|넓|넉넉|여유)|(여유로운|넓은|넉넉한|전용)\s*주차\s*(장|공간)|주차\s*(편(해|했|리)|지원|등록|대수)|발레|발렛'),
        neg: RegExp(
            r'주차\s*(장|공간)?\s*(은|는|이|가)?\s*((따로|전혀|별도|거의)\s*)?(불가|안\s*(돼|됨)|어렵|없|힘들|협소|헬|지옥|비추|불편|x|X)|주차\s*(가|는)?\s*안\s*(돼|됨)|(유료|공영)\s*주차장\s*(을\s*)?(이용|추천)|주차\s*(정보)?\s*[:：]\s*((인근|근처|주변)\s*)?\S*\s*공영\s*주차장|전용\s*주차\s*(장|공간)\s*(이|은)?\s*((전혀|따로)\s*)?없'),
      ),
    ],
    // 깨끗한지가 아니라 매장 안인지만 본다. AI가 실패했을 때, 그리고 AI가 모른다·엇갈린다고 할 때 쓴다 ([combine]).
    // '남녀 공용'·'남/녀 공용', '매장 내부 공용 화장실'은 매장 안일 수 있어서 밖으로 세지 않는다.
    '매장 안 화장실': [
      _Spec(
        hit: RegExp(r'화장실'),
        pos: RegExp(
            r'(내부|매장\s*(안|내)|실내|가게\s*안|카페\s*안|안쪽)\s*(에\s*)?(있는\s*)?((남\s?/?\s?[녀여]\s*)?공용\s*)?화장실|화장실\s*(이|은|도)?\s*[:：]?\s*(내부|매장\s*(안|내)|실내|가게\s*안|카페\s*안|안에|안쪽)'),
        neg: RegExp(
            r'(외부|건물|상가)\s*((내|안)\s*)?(공용\s*)?화장실|(?<!(남\s?/?\s?[녀여]|내부|실내|(매장|가게|카페)\s?(안|내))\s?)공용\s*화장실|화장실\s*(이|은|는)?\s*((매장|가게|카페)\s*)?(외부|밖|건물|상가|(?<!남\s?/?\s?[녀여]\s?)공용|비밀번호|열쇠)|화장실\s*[:：]\s*((매장|가게|카페)\s*)?(외부|밖)|화장실\s*(이|은)?\s*(따로\s*)?없'),
      ),
    ],
  };

  /// 블로그 글(제목·미리보기·블로그 이름)로 조건 판단. 순수 함수 (테스트용으로 따로 둔다).
  /// - 제목에 가게 이름 핵심([core])이 있고 모음·일기 글이 아닌 글만 쓴다.
  /// - [area]가 있으면(지점 이름이 붙은 가게·짧은 이름) 글에 그 동네 말이 하나라도 있어야 쓴다 (같은 이름 다른 가게 글 막기).
  /// - 글마다 '안 된다'를 먼저 보고, 아니면 '된다'를 본다. 같은 블로그 글은 한 번만 센다.
  /// - 된다는 블로그만 있으면 yes, 안 된다는 블로그만 있으면 no, 둘 다 있으면 mixed, 없으면 unknown.
  static ConditionEvidence judge(
    String label,
    List<ConditionPost> posts, {
    required String core,
    List<String> area = const [],
  }) {
    final specs = _specs[label];
    if (specs == null || core.isEmpty) return ConditionEvidence(label, ConditionVerdict.unknown);
    final yesBlogs = <String>{};
    final noBlogs = <String>{};
    String? yesQuote;
    String? noQuote;
    for (final post in usablePosts(posts, core: core, area: area)) {
      final whole = '${post.title} / ${post.body}';
      for (final spec in specs) {
        final text = spec.clean == null ? whole : whole.replaceAll(spec.clean!, '');
        if (!spec.hit.hasMatch(text)) continue;
        final no = spec.neg?.firstMatch(text);
        if (no != null) {
          noBlogs.add(post.blog);
          noQuote ??= quoteAround(text, no);
          continue;
        }
        final yes = spec.pos?.firstMatch(text);
        if (yes != null) {
          yesBlogs.add(post.blog);
          yesQuote ??= quoteAround(text, yes);
        }
      }
    }
    if (yesBlogs.isNotEmpty && noBlogs.isEmpty) {
      return ConditionEvidence(label, ConditionVerdict.yes, quote: yesQuote ?? '', blogs: yesBlogs.length);
    }
    if (noBlogs.isNotEmpty && yesBlogs.isEmpty) {
      return ConditionEvidence(label, ConditionVerdict.no, quote: noQuote ?? '', blogs: noBlogs.length);
    }
    if (yesBlogs.isNotEmpty) {
      return ConditionEvidence(label, ConditionVerdict.mixed, blogs: yesBlogs.length + noBlogs.length);
    }
    return ConditionEvidence(label, ConditionVerdict.unknown);
  }

  /// 근거로 쓸 수 있는 글: 제목에 가게 이름 핵심([core])이 있고 모음·일기 글이 아닌 글 (태그를 지운 제목·본문).
  /// [area]가 있으면(지점 이름이 붙은 가게·짧은 이름) 글에 그 동네 말이 하나라도 있어야 한다.
  static List<({String blog, String title, String body})> usablePosts(
    List<ConditionPost> posts, {
    required String core,
    List<String> area = const [],
  }) {
    if (core.isEmpty) return const [];
    final out = <({String blog, String title, String body})>[];
    for (final post in posts) {
      final title = plain(post.title);
      if (!PlaceInfoService.normalizeName(title).contains(core) || listTitle.hasMatch(title)) continue;
      if (otherBranch(title, core, area)) continue;
      final body = plain(post.contents);
      if (area.isNotEmpty) {
        final normalized = PlaceInfoService.normalizeName('$title $body');
        if (!area.any((a) => a.isNotEmpty && normalized.contains(a))) continue;
      }
      out.add((blog: post.blog.isEmpty ? '$title / $body' : post.blog, title: title, body: body));
    }
    return out;
  }

  /// 제목이 같은 이름의 다른 지점 글인지 (예: '가원 망원본점'을 찾았는데 제목이 "가원 연남점").
  /// [area](지점·동네 말)가 있을 때만 본다. '○○점'의 ○○가 두 글자 이상이고 지점·동네 말과 겹치지 않으면 다른 지점
  /// ('본점'·'장점'처럼 한 글자는 보지 않는다). 12/03 실제 글 시험에서 다른 지점 글이 화장실 판단을 엇갈리게 했다.
  static bool otherBranch(String title, String core, List<String> area) {
    if (core.isEmpty || area.isEmpty) return false;
    final text = title.toLowerCase().replaceAll(RegExp(r'[^0-9a-z가-힣]+'), ' ');
    final name = core.split('').map(RegExp.escape).join(r'\s?');
    // 지점 이름은 열 글자까지 본다 (12/05 '메가MGC커피 합정역점'을 찾았는데 "메가MGC커피 마포한강푸르지오점" 글을 썼다)
    for (final m in RegExp('$name\\s?([0-9a-z가-힣]{2,10})점(?![0-9a-z가-힣])').allMatches(text)) {
      final branch = m[1]!;
      if (!area.any((a) => a.isNotEmpty && (branch.contains(a) || a.contains(branch)))) return true;
    }
    return false;
  }

  // ===== AI가 후기를 읽는 조건 (2026-12-03, 실측 8.2·8.6) =====

  /// 후기를 AI가 읽어서 판단하는 조건. 정해 둔 표현으로는 절반쯤만 맞았다 (실측 8.2).
  /// - 넓은 자리: '더 넓은 테이블', '아담해서 좋다'처럼 표현만으로는 헷갈린다.
  /// - 매장 안 화장실: "매장 안인데 남녀 공용", "건물 화장실인데 깨끗하고 남녀 따로"처럼 위치와 다른 말이 섞인다.
  static const Set<String> aiRead = {'넓은 자리', '매장 안 화장실'};

  /// AI에게 보여 줄 조각 수 (가게·조건마다, 블로그마다 하나)와 조건 말 앞뒤 글자 수
  static const int maxSnippets = 4;
  static const int snippetRadius = 90;

  /// AI에게 읽힐 후기 조각: 근거로 쓸 수 있는 글 중 조건 말이 나오는 글. "제목 / 조건 말 앞뒤 [snippetRadius]자"
  /// 정해 둔 '된다·안 된다' 표현에 걸린 글을 먼저 넣는다 ("화장실에 티슈 대신 손수건"처럼 말만 나온 글이
  /// "화장실도 실내에 있어서 좋았다" 같은 글을 밀어내지 않게).
  static List<String> snippetsFor(
    String label,
    List<ConditionPost> posts, {
    required String core,
    List<String> area = const [],
  }) {
    final specs = _specs[label];
    if (specs == null) return const [];
    final found = <({String blog, String text, bool telling})>[];
    final blogs = <String>{};
    for (final post in usablePosts(posts, core: core, area: area)) {
      if (blogs.contains(post.blog)) continue;
      for (final spec in specs) {
        String clean(String s) => spec.clean == null ? s : s.replaceAll(spec.clean!, '');
        final title = clean(post.title);
        final body = clean(post.body);
        final m = spec.neg?.firstMatch(body) ?? spec.pos?.firstMatch(body) ?? spec.hit.firstMatch(body);
        if (m == null && !spec.hit.hasMatch(title)) continue;
        final start = m == null ? 0 : math.max(0, m.start - snippetRadius);
        final end = m == null ? math.min(body.length, snippetRadius * 2) : math.min(body.length, m.end + snippetRadius);
        final whole = '$title / $body';
        found.add((
          blog: post.blog,
          text: '$title / ${start > 0 ? '…' : ''}${cut(body, start, end).trim()}${end < body.length ? '…' : ''}',
          telling: spec.neg?.hasMatch(whole) == true || spec.pos?.hasMatch(whole) == true,
        ));
        blogs.add(post.blog);
        break;
      }
    }
    return [
      ...found.where((f) => f.telling).map((f) => f.text),
      ...found.where((f) => !f.telling).map((f) => f.text),
    ].take(maxSnippets).toList();
  }

  /// AI에게 알려 주는 조건 뜻 (무엇이 근거이고 무엇이 아닌지). 12/03 실제 글 107곳으로 시험하며 고침.
  static const Map<String, String> _aiMeaning = {
    '넓은 자리': '매장(공간)이 넓거나 자리가 많아 여럿이 앉기 좋다는 말이 있으면 된다. '
        '좁다·아담하다·넓은 편은 아니다·자리가 적다는 말이 있으면 안 된다. '
        '테이블 하나·창문·화장실이 넓다는 말, "넓은 자리(테이블)에 앉았다", 다른 가게와 비교한 말, 메뉴 이름은 근거가 아니다.',
    '매장 안 화장실': '화장실이 매장(가게) 안에 있다는 말만 근거다. 예: "매장 안", "매장 내", "내부 화장실", "매장 내부 공용 화장실", "실내", "안쪽에 화장실", "윗층 매장에 있다"(매장이 두 층일 때). '
        '매장 문을 나가서 쓰는 화장실은 안 된다: 건물 화장실, 건물 안·건물 내부에 있는 화장실, 상가·건물 공용 화장실, "화장실 외부", 밖·건물로 나가야 함, 비밀번호·열쇠를 받아 씀. '
        '남녀 구분·남녀 공용·깨끗하다·넓다·"화장실 있음"은 위치가 아니라서 근거가 아니다.',
  };

  static const String aiSystem =
      '너는 블로그 후기 조각을 읽고 가게가 조건에 맞는지 판단한다. 조각에 적힌 말만 근거로 삼고 지어내지 않는다. 판단할 말이 없으면 모름으로 둔다.';

  /// AI 판단 부탁 (후보 번호 c0, c1… = [items] 순서, 조각 번호 1부터)
  static String aiPrompt(List<AiConditionItem> items) {
    final labels = {for (final item in items) item.label};
    final lines = [
      for (var i = 0; i < items.length; i++) ...[
        'c$i. ${items[i].name} (${items[i].kind}) — ${items[i].label}',
        for (var j = 0; j < items[i].snippets.length; j++) '  ${j + 1}) ${items[i].snippets[j]}',
      ],
    ];
    return '''
가게마다 블로그 후기 조각을 읽고, 그 가게가 조건에 맞는지 판단해 줘.

조건 뜻:
${[for (final l in labels) '- $l: ${_aiMeaning[l] ?? ''}'].join('\n')}

판단:
- 조각은 "글 제목 / 글 일부"다. 제목의 말도 근거가 된다. 같은 이름의 다른 지점(이름 뒤 '○○점'이 다른 글) 얘기는 근거가 아니다.
- 된다 / 안 된다: 근거가 되는 말이 조각에 있을 때만. 근거가 아닌 말은 세지 않는다.
- 엇갈림: 근거가 되는 말끼리 서로 다를 때만 (한 조각은 된다, 다른 조각은 안 된다).
- 모름: 근거가 되는 말이 없거나, 그 가게 얘기가 아닐 때.
- quote: 판단에 쓴 말을 한 조각에서 이어지는 그대로 옮겨 적어 (8~40자). 여러 곳을 합치거나 말을 더하거나 고치지 마.
  post: 그 조각 번호. 엇갈림·모름이면 quote는 빈 문자열, post는 0.

후보 (번호. 가게 이름 (종류) — 조건, 아래는 후기 조각):
${lines.join('\n')}
''';
  }

  /// AI 답 형식
  static final Schema aiSchema = Schema.object(properties: {
    'answers': Schema.array(
      items: Schema.object(
        properties: {
          'id': Schema.string(description: '후보 번호 (예: c0)'),
          'verdict': Schema.enumString(enumValues: ['된다', '안 된다', '엇갈림', '모름']),
          'post': Schema.integer(description: '근거 조각 번호 (엇갈림·모름이면 0)'),
          'quote': Schema.string(description: '조각에서 그대로 옮긴 근거 말 (엇갈림·모름이면 빈 문자열)'),
        },
        optionalProperties: ['post', 'quote'],
      ),
    ),
  });

  /// AI 답 → 후보 번호별 판단. 된다·안 된다는 근거 말이 조각에 정말 있을 때만 믿는다 ([verifiedQuote]).
  /// 답이 없거나 믿을 수 없는 후보는 빠진다 (부르는 쪽이 표현 판단을 그대로 쓴다).
  static Map<int, ConditionEvidence> parseAi(Map<String, dynamic> json, List<AiConditionItem> items) {
    final out = <int, ConditionEvidence>{};
    final answers = json['answers'];
    if (answers is! List) return out;
    for (final a in answers) {
      if (a is! Map) continue;
      final index = int.tryParse('${a['id'] ?? ''}'.trim().replaceFirst(RegExp(r'^[cC]'), ''));
      if (index == null || index < 0 || index >= items.length || out.containsKey(index)) continue;
      final item = items[index];
      final verdict = switch ('${a['verdict'] ?? ''}'.trim()) {
        '된다' => ConditionVerdict.yes,
        '안 된다' => ConditionVerdict.no,
        '엇갈림' => ConditionVerdict.mixed,
        '모름' => ConditionVerdict.unknown,
        _ => null,
      };
      switch (verdict) {
        case null:
          continue;
        case ConditionVerdict.unknown:
          out[index] = ConditionEvidence(item.label, verdict);
        case ConditionVerdict.mixed:
          // 조각이 하나면 엇갈릴 수 없다
          if (item.snippets.length >= 2) {
            out[index] = ConditionEvidence(item.label, verdict, blogs: item.snippets.length);
          }
        case ConditionVerdict.yes:
        case ConditionVerdict.no:
          final quote = verifiedQuote('${a['quote'] ?? ''}', item.snippets);
          if (quote != null) out[index] = ConditionEvidence(item.label, verdict, quote: quote, blogs: 1);
      }
    }
    return out;
  }

  /// AI가 모른다·엇갈린다고 해도 표현의 된다·안 된다를 쓰는 조건.
  /// 화장실 표현은 매장 안인지 밖인지를 말할 때만 걸리게 좁혀 두었다 (12/03 실제 글 시험: AI는 '건물 내부'·'남녀 구분'을
  /// 매장 안으로 읽고 엇갈린다고 하거나, '공용 화장실 비번'을 모른다고 한 곳이 있었다).
  /// 넓은 자리 표현은 테이블·창 얘기에도 걸려서(어려운 14곳 중 2곳만 맞음) AI 판단을 그대로 쓴다.
  static const Set<String> regexWhenAiUnsure = {'매장 안 화장실'};

  /// 표현 판단([judge])과 AI 판단([parseAi])을 합친다. AI 답이 없으면(실패·근거 말을 못 찾음) 표현 판단.
  static ConditionEvidence combine(String label, ConditionEvidence byRegex, ConditionEvidence? byAi) {
    if (byAi == null) return byRegex;
    bool sure(ConditionEvidence e) => e.verdict == ConditionVerdict.yes || e.verdict == ConditionVerdict.no;
    if (regexWhenAiUnsure.contains(label) && !sure(byAi) && sure(byRegex)) return byRegex;
    if (quoteDisagrees(label, byAi)) return byRegex;
    return byAi;
  }

  /// AI가 옮긴 근거 말을 정해 둔 표현으로 읽으면 AI 판단과 반대인지 보는 조건.
  /// 넓은 자리만 본다: 2026-12-07 바뀐 설문 반영 확인 S6에서 AI가 "매장 내부가 넓은 편이라 갈 때마다 자리가 있었어요",
  /// "자체는 넓은 편이라 괜찮았습니다", "공간도 적당히 넓은 편이랍니다"를 옮겨 놓고 '안 된다'로 답했다 (3곳 모두 화면에 '좁다는 후기').
  /// 화장실은 한 말에 매장 안·건물 화장실이 같이 나오는 일이 많아(12/03 실제 글 시험) 보지 않는다.
  static const Set<String> quoteChecked = {'넓은 자리'};

  /// AI 판단(된다·안 된다)과 그 근거 말([ConditionEvidence.quote])을 표현으로 읽은 뜻이 반대인지.
  /// 표현은 [judge]처럼 '안 된다'를 먼저 본다. 근거 말이 어느 표현에도 안 걸리면 반대로 보지 않는다 (AI 판단을 쓴다).
  static bool quoteDisagrees(String label, ConditionEvidence byAi) {
    if (!quoteChecked.contains(label) || byAi.quote.isEmpty) return false;
    final specs = _specs[label];
    if (specs == null) return false;
    for (final spec in specs) {
      final text = spec.clean == null ? byAi.quote : byAi.quote.replaceAll(spec.clean!, '');
      if (spec.neg?.hasMatch(text) == true) return byAi.verdict == ConditionVerdict.yes;
      if (spec.pos?.hasMatch(text) == true) return byAi.verdict == ConditionVerdict.no;
    }
    return false;
  }

  /// AI가 옮긴 근거 말이 조각에 정말 있는지 (글자·숫자만 맞춰 본다: 띄어쓰기·기호·이모지는 보지 않는다).
  /// 있으면 보여 줄 인용(조각에 적힌 그대로), 없으면 null
  static String? verifiedQuote(String quote, List<String> snippets) {
    final letter = RegExp(r'[\p{L}\p{N}]', unicode: true);
    final key = quote.split('').where(letter.hasMatch).join();
    if (key.length < 4) return null;
    for (final snippet in snippets) {
      // 조각의 글자·숫자만 이어 붙이고, 각 글자가 조각의 몇 번째였는지 기억한다
      final at = <int>[];
      final squashed = StringBuffer();
      for (var i = 0; i < snippet.length; i++) {
        final c = snippet[i];
        if (letter.hasMatch(c)) {
          squashed.write(c);
          at.add(i);
        }
      }
      final found = squashed.toString().indexOf(key);
      if (found < 0) continue;
      final start = at[found];
      final end = at[found + key.length - 1] + 1;
      var shown = cut(snippet, start, end).replaceAll(RegExp(r'[·"“”…]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
      if (shown.length > 50) shown = cut(shown, 0, 50).trim();
      return '…$shown…';
    }
    return null;
  }

  /// 같은 이름 다른 가게 글을 막는 동네 말. 지점 이름이 붙은 가게(예: "스타벅스 성수역점")나 두 글자 이하 이름만.
  /// 지점 이름("성수역" → "성수")과 동 이름("성수동2가" → "성수동")
  static List<String> areaWordsFor(KakaoPlace place) {
    final tokens = place.name.trim().split(RegExp(r'\s+'));
    final branch = tokens.length > 1 && tokens.last.endsWith('점') ? tokens.last : '';
    final core = PlaceInfoService.coreName(place.name);
    if (branch.isEmpty && core.length > 2 && ChainStore.brandOf(place.name, place.categoryName) == null) {
      return const [];
    }
    final words = <String>{};
    if (branch.isNotEmpty) {
      var b = PlaceInfoService.normalizeName(branch.substring(0, branch.length - 1));
      if (b.endsWith('역') && b.length > 2) b = b.substring(0, b.length - 1);
      if (b.length >= 2) words.add(b);
    }
    final parts = place.addressName.split(' ');
    if (parts.length >= 3) {
      // "성수동2가" → "성수동", "종로1가" → "종로"
      final d = PlaceInfoService.normalizeName(parts[2].replaceAll(RegExp(r'\d+가$'), ''));
      if (d.length >= 2) words.add(d);
      // "성수동" → "성수"도 (글에는 "성수 카페"처럼 '동' 없이 쓰는 일이 많다)
      if (d.endsWith('동') && d.length >= 3) words.add(d.substring(0, d.length - 1));
    }
    return words.toList();
  }

  /// 태그·기호를 지운 글
  /// (블로그 글에는 보이지 않는 폭 없는 공백(​)이 많다. 남겨 두면 AI가 옮긴 근거 말과 맞춰 볼 수 없다)
  static String plain(String s) => s
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&quot;', '"')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&#39;', "'")
      .replaceAllMapped(RegExp(r'&#(\d{2,5});'), (m) => String.fromCharCode(int.parse(m[1]!)))
      .replaceAll(RegExp('[​-‍⁠﻿]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// [text]의 [start]~[end]를 자른다. 이모지(두 칸짜리 글자)를 반으로 자르지 않게 끝을 조금 옮긴다.
  static String cut(String text, int start, int end) {
    bool low(int i) => i > 0 && i < text.length && (text.codeUnitAt(i) & 0xFC00) == 0xDC00;
    if (low(start)) start++;
    if (low(end)) end--;
    return start >= end ? '' : text.substring(start, end);
  }

  /// 근거로 보여 줄 짧은 인용 (찾은 말 앞 12자 ~ 뒤 24자). 확인한 정보 줄의 구분('·')·따옴표는 지운다.
  static String quoteAround(String text, Match m) {
    final start = math.max(0, m.start - 12);
    final end = math.min(text.length, m.end + 24);
    final shown = cut(text, start, end)
        .replaceAll(RegExp(r'[·"“”]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return '${start > 0 ? '…' : ''}$shown${end < text.length ? '…' : ''}';
  }

  /// 확인한 정보 줄에 넣는 근거 (모르면 빈 글)
  static String evidenceText(ConditionEvidence e) => switch (e.verdict) {
        ConditionVerdict.yes => e.quote.isEmpty ? yesPhrase(e.label) : '${yesPhrase(e.label)} "${e.quote}"',
        ConditionVerdict.no => e.quote.isEmpty ? noPhrase(e.label) : '${noPhrase(e.label)} "${e.quote}"',
        ConditionVerdict.mixed => mixedPhrase(e.label),
        ConditionVerdict.unknown => '',
      };

  /// 확인한 정보 줄에서 조건 근거를 다시 읽는다 (모임 만족도·화면). 조건 이름 → 판단
  static Map<String, ConditionVerdict> verdictsIn(String verified) {
    final out = <String, ConditionVerdict>{};
    for (final part in verified.split(' · ')) {
      final p = part.trim();
      for (final label in _phrases.keys) {
        if (p.startsWith(yesPhrase(label))) {
          out[label] = ConditionVerdict.yes;
        } else if (p.startsWith(noPhrase(label))) {
          out[label] = ConditionVerdict.no;
        } else if (p.startsWith(mixedPhrase(label))) {
          out[label] = ConditionVerdict.mixed;
        }
      }
    }
    return out;
  }

  /// 확인한 정보 줄에서 기본 편의([basic])가 '있다'는 근거만 뺀 것 (AI에게 보여 줄 때, 2026-12-07 규칙 다시 짜기)
  static String withoutBasicYes(String verified) => verified
      .split(' · ')
      .where((part) => !basic.any((l) => part.trim().startsWith(yesPhrase(l))))
      .join(' · ');

  /// 확인한 정보 줄 중 조건 근거인 부분 (화면에서 따로 보여 준다).
  /// [withCommon]이 false면 공통 조건(주차·매장 안 화장실)의 근거는 뺀다. 장소 카드는 이렇게 쓴다
  /// (2026-12-07 사용자 의견: 코스의 장소마다 밑에 화장실 얘기만 줄지어 나왔다. 공통 조건은 후보 순서에만 쓴다).
  static List<String> evidenceParts(String verified, {bool withCommon = true}) => [
        for (final part in verified.split(' · '))
          if (_phrases.keys.any((l) =>
              (withCommon || !common.contains(l)) &&
              (part.trim().startsWith(yesPhrase(l)) ||
                  part.trim().startsWith(noPhrase(l)) ||
                  part.trim().startsWith(mixedPhrase(l)))))
            part.trim(),
      ];

  /// 조건 근거를 뺀 확인한 정보 줄
  static String withoutEvidence(String verified) {
    final evidence = evidenceParts(verified).toSet();
    return verified.split(' · ').map((p) => p.trim()).where((p) => p.isNotEmpty && !evidence.contains(p)).join(' · ');
  }

  /// 후보 줄 세우기용 조건 점수 (0이 가장 좋다, 최대 3): 맞으면 0, 모르거나 엇갈리면 1, 안 맞으면 2를 더한다.
  static int rank(Iterable<ConditionVerdict> verdicts) {
    var sum = 0;
    for (final v in verdicts) {
      sum += switch (v) {
        ConditionVerdict.yes => 0,
        ConditionVerdict.no => 2,
        _ => 1,
      };
    }
    return math.min(sum, 3);
  }
}

/// 조건 판단 결과
enum ConditionVerdict { yes, no, mixed, unknown }

/// 조건 하나의 판단과 근거
class ConditionEvidence {
  final String label;
  final ConditionVerdict verdict;

  /// 근거 글에서 찾은 말 앞뒤 (yes·no일 때만)
  final String quote;

  /// 근거가 된 블로그 수
  final int blogs;

  const ConditionEvidence(this.label, this.verdict, {this.quote = '', this.blogs = 0});
}

/// 블로그 검색 결과 글 하나
typedef ConditionPost = ({String title, String contents, String blog});

/// AI에게 판단을 부탁할 것 하나 (가게 하나의 조건 하나와 후기 조각)
typedef AiConditionItem = ({String name, String kind, String label, List<String> snippets});

/// AI 호출 (부탁, 답 형식, 지시 → JSON). 테스트에서 바꿔 끼운다.
typedef ConditionAi = Future<Map<String, dynamic>> Function(String prompt, Schema schema, String system);

/// 조건어 하나의 표현 목록. 글에 [hit]이 있어야 보고, [neg]를 먼저 본 뒤 [pos]를 본다.
class _Spec {
  final RegExp hit;
  final RegExp? pos;
  final RegExp? neg;

  /// 판단 전에 지우는 말 (룸: 쇼룸·티룸 등)
  final RegExp? clean;

  _Spec({required this.hit, this.pos, this.neg, this.clean});
}

/// 후보 가게의 칸별 조건을 블로그 후기로 확인한다 (카카오 블로그 검색, 무료).
/// 조건 하나에 검색 한 번: "가게 이름 + 구 + 조건어", 정확도순 10개. 실패하면 unknown (조건 때문에 빼지 않는다).
/// 넓은 자리·매장 안 화장실([PlaceConditions.aiRead])은 그다음 AI가 후기 조각을 읽고 판단한다 (칸마다 AI 한 번).
class PlaceConditionService {
  static const String _url = 'https://dapi.kakao.com/v2/search/blog';
  static const Duration timeout = Duration(seconds: 10);

  /// AI가 후기를 읽는 시간 한도. 넘으면 정해 둔 표현으로 판단한다 (코스 만들기가 늦어지지 않게)
  static const Duration aiTimeout = Duration(seconds: 6);

  /// 가게 key + 조건 → 판단 (앱이 켜져 있는 동안만). AI 호출이 실패한 판단은 남기지 않는다 (다음에 다시 읽게)
  static final Map<String, ConditionEvidence> _cache = {};

  /// 가게 key + 조건 → 블로그 글 (AI가 실패해서 다시 확인할 때 검색을 또 하지 않게)
  static final Map<String, List<ConditionPost>> _postCache = {};

  /// 가게 key → 앉을 자리 판단 (카페 칸, 앱이 켜져 있는 동안만). 검색이 실패한 판단은 남기지 않는다
  static final Map<String, SeatEvidence> _seatCache = {};

  /// 테스트에서 블로그 검색·AI 대신 쓸 함수 (가게, 조건 → 판단)
  @visibleForTesting
  static Future<ConditionEvidence> Function(KakaoPlace place, String label)? debugCheck;

  /// 테스트에서 앉을 자리 블로그 검색 대신 쓸 함수 (가게 → 판단)
  @visibleForTesting
  static Future<SeatEvidence> Function(KakaoPlace place)? debugSeats;

  @visibleForTesting
  static void clearCache() {
    _cache.clear();
    _postCache.clear();
    _seatCache.clear();
  }

  final String _apiKey;
  final ConditionAi _ai;

  /// [apiKey]·[ai]는 테스트용 (기본: 앱의 카카오 키, Gemini)
  PlaceConditionService({String? apiKey, ConditionAi? ai})
      : _apiKey = apiKey ?? ApiKeys.kakaoRestApiKey,
        _ai = ai ?? _gemini;

  static Future<Map<String, dynamic>> _gemini(String prompt, Schema schema, String system) =>
      GeminiService.generateJson(prompt, schema: schema, systemInstruction: system, timeout: aiTimeout);

  static String _key(KakaoPlace place, String label) => '${PlaceInfoService.keyOf(place)}|$label';

  /// 여러 가게의 자리 조건을 같이 확인한다 (코스 엔진: 칸마다 확인하는 앞의 5곳). 결과는 [places] 순서,
  /// 가게마다 [labels] 중 후기로 보는 조건만 그 순서대로.
  /// 1. 가게·조건마다 블로그 검색 한 번 (모두 동시에)
  /// 2. 정해 둔 표현으로 판단
  /// 3. AI로 읽는 조건은 조각이 있는 것만 모아 AI에게 한 번에 읽힌다. AI가 답하지 못했거나
  ///    근거 말을 조각에서 찾을 수 없는 것은 2의 판단을 그대로 쓴다 ([PlaceConditions.combine]).
  Future<List<List<ConditionEvidence>>> checkPlaces(List<KakaoPlace> places, List<String> labels) async {
    final review = labels.where(PlaceConditions.byReview).toList();
    if (review.isEmpty) return [for (final _ in places) const <ConditionEvidence>[]];
    final test = debugCheck;
    if (test != null) {
      return Future.wait([for (final p in places) Future.wait([for (final l in review) test(p, l)])]);
    }

    final pairs = [
      for (var i = 0; i < places.length; i++)
        for (var j = 0; j < review.length; j++) (i: i, j: j),
    ];
    final result = [
      for (final _ in places) [for (final l in review) ConditionEvidence(l, ConditionVerdict.unknown)],
    ];
    final posts = await Future.wait([
      for (final pair in pairs)
        _cache.containsKey(_key(places[pair.i], review[pair.j]))
            ? Future<List<ConditionPost>?>.value(null)
            : _fetch(places[pair.i], review[pair.j]),
    ]);

    final items = <AiConditionItem>[];
    final itemPairs = <({int i, int j})>[];
    for (var k = 0; k < pairs.length; k++) {
      final (:i, :j) = pairs[k];
      final place = places[i];
      final label = review[j];
      final cached = _cache[_key(place, label)];
      if (cached != null) {
        result[i][j] = cached;
        continue;
      }
      final found = posts[k];
      if (found == null) continue; // 검색 실패: 모름 (남기지 않는다)
      final core = PlaceInfoService.coreName(place.name);
      final area = PlaceConditions.areaWordsFor(place);
      final judged = PlaceConditions.judge(label, found, core: core, area: area);
      result[i][j] = judged;
      final snippets = PlaceConditions.aiRead.contains(label)
          ? PlaceConditions.snippetsFor(label, found, core: core, area: area)
          : const <String>[];
      if (snippets.isEmpty) {
        // 표현으로 보는 조건, 또는 판단할 글이 없어 AI도 모르는 것
        _cache[_key(place, label)] = judged;
        continue;
      }
      items.add((name: place.name, kind: place.categoryName.split('>').last.trim(), label: label, snippets: snippets));
      itemPairs.add((i: i, j: j));
    }
    if (items.isEmpty) return result;

    try {
      final json = await _ai(PlaceConditions.aiPrompt(items), PlaceConditions.aiSchema, PlaceConditions.aiSystem)
          .timeout(aiTimeout);
      final read = PlaceConditions.parseAi(json, items);
      for (var k = 0; k < items.length; k++) {
        final (:i, :j) = itemPairs[k];
        final evidence = PlaceConditions.combine(review[j], result[i][j], read[k]);
        result[i][j] = evidence;
        _cache[_key(places[i], review[j])] = evidence;
      }
    } catch (e) {
      debugPrint('조건 후기 AI 판단 실패 (표현으로 판단): $e');
    }
    return result;
  }

  /// 카페 칸 후보가 앉아서 시간을 보낼 수 있는 곳인지 블로그 후기로 본다 ([CafeSeating], 2026-12-05).
  /// 가게마다 "가게 이름 + 구 + 좌석" 검색 한 번 (모두 동시에, 카카오 블로그 검색은 무료). 결과는 [places] 순서.
  /// 검색이 실패하면 모름 (그때는 '좌석 있음' 후기가 있어야 넣는 곳만 빠진다, [CafeSeating.allowed])
  Future<List<SeatEvidence>> checkSeats(List<KakaoPlace> places) {
    final test = debugSeats;
    if (test != null) return Future.wait(places.map(test));
    return Future.wait(places.map(_seatOf));
  }

  Future<SeatEvidence> _seatOf(KakaoPlace place) async {
    final key = PlaceInfoService.keyOf(place);
    final cached = _seatCache[key];
    if (cached != null) return cached;
    final posts = await _fetchWord(place, CafeSeating.queryWord, '$key|${CafeSeating.label}');
    if (posts == null) return const SeatEvidence.unknown();
    final seat = CafeSeating.judgePlace(place, posts);
    _seatCache[key] = seat;
    return seat;
  }

  /// 블로그 글 ("가게 이름 + 구 + 조건어", 정확도순 10개). 키가 없거나 실패하면 null.
  Future<List<ConditionPost>?> _fetch(KakaoPlace place, String label) {
    final word = PlaceConditions.queryWord(label);
    if (word == null) return Future.value(null);
    return _fetchWord(place, word, _key(place, label));
  }

  /// 블로그 글 ("가게 이름 + 구 + [word]", 정확도순 10개, [key]로 남긴다). 키가 없거나 실패하면 null.
  Future<List<ConditionPost>?> _fetchWord(KakaoPlace place, String word, String key) async {
    if (_apiKey.isEmpty || PlaceInfoService.coreName(place.name).isEmpty) return null;
    final cached = _postCache[key];
    if (cached != null) return cached;
    final parts = place.addressName.split(' ');
    final region = parts.length >= 2 ? parts[1] : '';
    final query = [place.name, region, word].where((s) => s.isNotEmpty).join(' ');
    try {
      final uri = Uri.parse(_url).replace(queryParameters: {'query': query, 'sort': 'accuracy', 'size': '10'});
      final response = await http.get(uri, headers: {'Authorization': 'KakaoAK $_apiKey'}).timeout(timeout);
      if (response.statusCode != 200) {
        debugPrint('조건 후기 검색 실패 (${place.name} $word): ${response.statusCode}');
        return null;
      }
      final documents = (jsonDecode(response.body) as Map<String, dynamic>)['documents'];
      if (documents is! List) return null;
      final posts = <ConditionPost>[
        for (final d in documents.whereType<Map<String, dynamic>>())
          (
            title: '${d['title'] ?? ''}',
            contents: '${d['contents'] ?? ''}',
            blog: '${d['blogname'] ?? d['url'] ?? ''}',
          ),
      ];
      _postCache[key] = posts;
      return posts;
    } catch (e) {
      debugPrint('조건 후기 검색 실패 (${place.name} $word): $e');
      return null;
    }
  }
}
