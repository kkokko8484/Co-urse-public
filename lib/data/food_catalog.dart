/// '먹고 싶은 음식' 표 (2026-12-08 사용자 요청: 1·2·3순위 + 세부 종류).
/// 설문 칩([FoodPicker]), 혼자·모임 코스 엔진의 검색어·맞는지 판단, 탐색 탭 '내 취향 맞춤'이 이 표 하나를 쓴다.
///
/// 저장값([UserPreferences.foodTypes], 모임 응답, [CourseFlowData.foodTypes])은 순서 있는 이름 목록이다.
/// - 갈래 이름(예: '한식'): 그 갈래 안에서 아무거나
/// - 세부 이름(예: '국물요리'): 그 세부만. 같은 갈래의 '아무거나'와 함께 들어가지 않는다 ([normalize]).
/// - 표에 없는 값(예: '마라탕'): 직접 적은 음식. 순위 칩 뒤에 둔다.
/// 순위는 갈래가 처음 나온 순서다 (누른 순서 = 순위, 3개까지). 예: [국물요리, 면요리, 일식, 마라탕]
/// → 1순위 한식(국물요리, 면요리), 2순위 일식, 그 밖에 마라탕.
/// 이름은 모두 서로 다르다 (테스트). 예전 값(퓨전 → 아시아, 디저트 → 버림)은 [normalize]가 옮긴다.
library;

/// 세부 종류 하나 (예: 한식 > 국물요리)
class FoodKind {
  const FoodKind(
    this.label, {
    required this.queries,
    this.categories = const [],
    this.leaf = const [],
    this.words = const [],
    this.except = const [],
  });

  /// 칩에 쓰는 이름이자 저장값
  final String label;

  /// 카카오 검색어 (앞의 것부터)
  final List<String> queries;

  /// 카카오 업종 단계 중 하나가 이 이름과 똑같으면 이 종류 (예: '해장국', '찌개,전골')
  final List<String> categories;

  /// 업종 마지막 단계가 이 이름과 똑같으면 이 종류 (아래로 더 나뉘는 단계. 예: '육류,고기'는 족발·삼계탕도 품어서 끝일 때만)
  final List<String> leaf;

  /// 가게 이름에 이 낱말이 있으면 이 종류
  final List<String> words;

  /// 가게 이름에 이 낱말이 있으면 이 종류가 아니다 (예: 고기구이의 '갈비탕', 면요리의 '쌀국수')
  final List<String> except;

  /// 이 가게(카카오 업종 [categoryName], 이름 [name])가 이 종류인지
  bool matches(String categoryName, String name) {
    if (except.any(name.contains)) return false;
    final segments = FoodCatalog.segmentsOf(categoryName);
    if (segments.any(categories.contains)) return true;
    if (segments.isNotEmpty && leaf.contains(segments.last)) return true;
    return words.any(name.contains);
  }
}

/// 갈래 하나 (예: 한식)
class FoodGroup {
  const FoodGroup(this.name, {required this.queries, this.word, this.kinds = const []});

  /// 칩에 쓰는 이름이자 저장값 ('아무거나')
  final String name;

  /// '아무거나'일 때 카카오 검색어 (예전 칩 검색어 그대로)
  final List<String> queries;

  /// 업종·이름에서 찾는 말 (없으면 [name]. 아시아는 카카오 업종 '아시아음식')
  final String? word;

  final List<FoodKind> kinds;

  /// 이 가게가 이 갈래인지 (예전 칩 판단: 업종·이름에 갈래 말이 있는지)
  bool matches(String categoryName, String name) => '$categoryName $name'.contains(word ?? this.name);

  /// 이 갈래이거나 이 갈래의 세부 종류 중 하나인지 ('같은 갈래의 다른 종류'를 볼 때)
  bool covers(String categoryName, String name) =>
      matches(categoryName, name) || kinds.any((k) => k.matches(categoryName, name));
}

class FoodCatalog {
  FoodCatalog._();

  /// 고를 수 있는 순위 수 (칩 갈래 3개까지)
  static const int maxRanks = 3;

  static const List<FoodGroup> groups = [
    FoodGroup(
      '한식',
      queries: ['한식 맛집', '한식'],
      kinds: [
        // 국밥·찌개·탕. 순대는 순댓국집이 많다
        FoodKind('국물요리',
            queries: ['국밥', '찌개', '해장국'],
            categories: ['설렁탕', '곰탕', '해장국', '감자탕', '국밥', '찌개,전골', '삼계탕', '두부전문점', '추어', '순대'],
            words: [
              '국밥', '찌개', '해장', '설렁탕', '곰탕', '감자탕', '삼계탕', '순대국', '순댓국', '순두부', //
              '추어탕', '매운탕', '갈비탕', '육개장', '전골', '뼈다귀', '닭한마리',
            ]),
        // 삼겹살·갈비·곱창. 갈비탕·갈비찜·백숙처럼 끓이거나 찐 것은 빼기
        FoodKind('고기구이',
            queries: ['고깃집', '삼겹살', '갈비'],
            categories: ['갈비', '삼겹살', '곱창,막창', '불고기,두루치기'],
            leaf: ['육류,고기'],
            words: ['고기', '삼겹', '갈비', '곱창', '막창', '대창', '숯불', '목살', '한우', '정육식당', '닭갈비'],
            except: ['탕', '찜', '전골', '백숙', '국밥', '국수', '만두', '족발', '보쌈', '샤브', '훠궈', '양꼬치', '장어', '생선', '조개']),
        FoodKind('면요리',
            queries: ['칼국수', '냉면', '국수'],
            categories: ['국수', '칼국수', '냉면'],
            words: ['칼국수', '냉면', '국수', '막국수', '밀면', '수제비', '콩국수'],
            except: ['쌀국수']),
        // 생선구이·회·해물. 추어탕집은 국물요리이기도 하다
        FoodKind('생선·해물',
            queries: ['생선구이', '해물', '횟집'],
            categories: ['해물,생선', '회'],
            words: [
              '생선', '해물', '횟집', '회센터', '물회', '아구', '아귀', '장어', '게장', '대게', //
              '조개', '낙지', '쭈꾸미', '주꾸미', '고등어', '갈치', '해산물',
            ]),
        FoodKind('백반·한정식',
            queries: ['한정식', '백반', '쌈밥'],
            categories: ['한정식', '쌈밥', '기사식당', '한식뷔페'],
            words: ['한정식', '백반', '쌈밥', '밥상', '집밥', '솥밥', '보리밥', '비빔밥', '기사식당']),
        FoodKind('족발·보쌈', queries: ['족발', '보쌈'], categories: ['족발,보쌈'], words: ['족발', '보쌈']),
      ],
    ),
    FoodGroup(
      '양식',
      queries: ['양식 맛집', '양식'],
      kinds: [
        FoodKind('파스타',
            queries: ['파스타', '이탈리안'],
            categories: ['이탈리안'],
            words: ['파스타', '이탈리', '트라토리아', '오스테리아', '리조또']),
        FoodKind('피자', queries: ['피자'], categories: ['피자'], words: ['피자']),
        FoodKind('스테이크', queries: ['스테이크'], categories: ['스테이크,립'], words: ['스테이크']),
        FoodKind('버거', queries: ['수제버거', '햄버거'], categories: ['햄버거'], words: ['버거']),
        FoodKind('브런치', queries: ['브런치'], categories: ['브런치'], words: ['브런치']),
      ],
    ),
    FoodGroup(
      '일식',
      queries: ['일식 맛집', '일식'],
      kinds: [
        FoodKind('초밥·회',
            queries: ['초밥', '스시'], categories: ['초밥,롤', '참치회'], words: ['초밥', '스시', '오마카세', '사시미', '참치']),
        // 카카오 '돈까스,우동'은 두 가게가 섞여 있어서 이름으로 가른다
        FoodKind('돈가스',
            queries: ['돈가스', '돈까스'],
            categories: ['돈까스,우동'],
            words: ['돈가스', '돈까스', '카츠', '가츠'],
            except: ['우동', '소바', '라멘']),
        FoodKind('라멘', queries: ['라멘'], categories: ['일본식라면'], words: ['라멘', '멘야', '츠케멘', '마제소바']),
        FoodKind('덮밥·우동',
            queries: ['덮밥', '우동'],
            categories: ['돈까스,우동'],
            words: ['덮밥', '우동', '소바', '규동', '텐동', '사케동', '가츠동', '돈부리', '카이센동'],
            except: ['돈가스', '돈까스', '카츠']),
      ],
    ),
    FoodGroup(
      '중식',
      queries: ['중식 맛집', '중식'],
      kinds: [
        // 카카오 '중국요리'에는 마라탕·양꼬치 집도 있어서 이름으로 뺀다
        FoodKind('짜장·짬뽕',
            queries: ['중국집', '짬뽕'],
            leaf: ['중국요리'],
            words: ['짬뽕', '짜장', '반점', '중화요리', '중국집', '탕수육'],
            except: ['마라', '훠궈', '양꼬치', '딤섬', '샤오롱바오']),
        FoodKind('마라탕·훠궈', queries: ['마라탕', '훠궈'], categories: ['훠궈', '마라탕'], words: ['마라', '훠궈']),
        FoodKind('양꼬치', queries: ['양꼬치'], categories: ['양꼬치'], words: ['양꼬치']),
        FoodKind('딤섬', queries: ['딤섬'], words: ['딤섬', '샤오롱바오', '소룡포']),
      ],
    ),
    FoodGroup(
      '분식',
      queries: ['분식 맛집', '분식'],
      kinds: [
        FoodKind('떡볶이', queries: ['떡볶이'], categories: ['떡볶이'], words: ['떡볶이']),
        FoodKind('김밥', queries: ['김밥'], categories: ['김밥'], words: ['김밥']),
        FoodKind('만두', queries: ['만두'], categories: ['만두'], words: ['만두']),
      ],
    ),
    // "아시아 맛집"으로 찾으면 상호에 '아시아'가 든 곳만 나와서 카카오 업종 '아시아음식'으로 찾는다
    FoodGroup(
      '아시아',
      queries: ['아시아음식', '베트남음식', '태국음식', '인도음식'],
      word: '아시아음식',
      kinds: [
        FoodKind('쌀국수', queries: ['쌀국수', '베트남음식'], categories: ['베트남음식'], words: ['쌀국수', '분짜', '반미', '베트남']),
        FoodKind('태국음식',
            queries: ['태국음식', '팟타이'],
            categories: ['태국음식'],
            words: ['태국', '타이', '팟타이', '똠얌'],
            except: ['타이거', '타이완']),
        FoodKind('인도·커리', queries: ['인도음식', '커리'], categories: ['인도음식'], words: ['인도', '커리', '카레', '탄두리']),
      ],
    ),
    FoodGroup('샐러드', queries: ['샐러드 맛집', '샐러드']),
  ];

  /// 설문 칩 순서의 갈래 이름 7개
  static final List<String> groupNames = [for (final g in groups) g.name];

  /// 예전 값 → 지금 이름 (2026-11 '퓨전' 칩은 아시아로 합쳤다)
  static const Map<String, String> legacyNames = {'퓨전': '아시아'};

  /// 예전에 음식 칩이던 값 중 지금은 읽지 않는 것 ('디저트'는 카페 칸 조건으로 갔다)
  static const Set<String> dropped = {'디저트', '기타'};

  static final Map<String, FoodGroup> _groupByName = {for (final g in groups) g.name: g};
  static final Map<String, FoodKind> _kindByLabel = {
    for (final g in groups)
      for (final k in g.kinds) k.label: k,
  };
  static final Map<String, FoodGroup> _groupOfKind = {
    for (final g in groups)
      for (final k in g.kinds) k.label: g,
  };

  static String _clean(String value) => legacyNames[value.trim()] ?? value.trim();

  /// 카카오 업종 '음식점 > 한식 > 해장국'의 단계들
  static List<String> segmentsOf(String categoryName) => [
        for (final s in categoryName.split('>'))
          if (s.trim().isNotEmpty) s.trim(),
      ];

  /// 갈래 이름인지 ('아무거나')
  static bool isGroup(String value) => _groupByName.containsKey(_clean(value));

  /// 세부 종류 (갈래·직접 적은 음식이면 null)
  static FoodKind? kind(String value) => _kindByLabel[_clean(value)];

  /// 갈래 이름으로 찾기
  static FoodGroup? group(String name) => _groupByName[name];

  /// 이 값이 속한 갈래 (갈래면 그 자신, 직접 적은 음식이면 null)
  static FoodGroup? groupOf(String value) {
    final v = _clean(value);
    return _groupByName[v] ?? _groupOfKind[v];
  }

  /// 표에 있는 값인지 (칩 갈래·세부). 아니면 직접 적은 음식이다.
  /// (예전에는 [OptionSets.foodTypes]에 있는지로 봤는데, 세부 종류도 칩이라 이것으로 본다)
  static bool isKnown(String value) => groupOf(value) != null;

  /// 직접 적은 음식 (표에 없는 값, 적은 순서)
  static List<String> typed(Iterable<String> values) => [
        for (final v in normalize(values))
          if (!isKnown(v)) v,
      ];

  /// 저장값을 지금 표에 맞게 (내 취향·모임 응답을 읽을 때, 설문 칩을 처음 채울 때):
  /// 예전 값은 옮기거나 버리고, 같은 값은 한 번만, 세부를 고른 갈래의 '아무거나'는 빼고,
  /// 갈래는 처음 나온 순서(순위)대로 모아서 앞에, 직접 적은 음식은 뒤에 둔다. 순위 수는 자르지 않는다 (예전 답은 4개 이상일 수 있다).
  static List<String> normalize(Iterable<String> values) {
    final order = <String>[];
    final picked = <String, List<String>>{};
    final typedFoods = <String>[];
    for (final raw in values) {
      final v = _clean(raw);
      if (v.isEmpty || dropped.contains(v)) continue;
      final g = groupOf(v);
      if (g == null) {
        if (!typedFoods.contains(v)) typedFoods.add(v);
        continue;
      }
      if (!picked.containsKey(g.name)) {
        order.add(g.name);
        picked[g.name] = [];
      }
      if (!isGroup(v) && !picked[g.name]!.contains(v)) picked[g.name]!.add(v);
    }
    return [
      for (final g in order) ...(picked[g]!.isEmpty ? [g] : picked[g]!),
      ...typedFoods,
    ];
  }

  /// 고른 갈래 이름 (순위대로)
  static List<String> rankedGroups(Iterable<String> values) => <String>{
        for (final v in values)
          if (groupOf(v)?.name case final g?) g,
      }.toList();

  /// [value]의 순위 단계 (1부터): 갈래가 처음 나온 순서. 직접 적은 음식은 모두 갈래 다음 단계
  /// (칩 없이 적기만 했으면 1). [values]에 없는 값이면 null.
  static int? levelOf(Iterable<String> values, String value) {
    final list = values.map(_clean).toList();
    final v = _clean(value);
    if (!list.contains(v)) return null;
    final ranked = rankedGroups(list);
    final g = groupOf(v);
    return g == null ? ranked.length + 1 : ranked.indexOf(g.name) + 1;
  }

  /// 순위 단계의 무게 (모임에서 음식 점수를 나눌 때): 1순위 3, 2순위 2, 3순위·직접 적은 음식 1
  static double rankWeight(int level) => switch (level) {
        1 => 3,
        2 => 2,
        _ => 1,
      };

  /// 한 사람의 음식마다 무게 (모두 더하면 1). 1순위 3 : 2순위 2 : 3순위·직접 적은 음식 1.
  /// 같은 갈래의 세부는 나누지 않고 그 순위 무게를 각자 가진다 (국물요리·면요리를 1순위로 고르면 둘 다 3).
  /// 예: [국물요리, 면요리, 일식] → 3/8, 3/8, 2/8
  static Map<String, double> weights(Iterable<String> values) {
    final list = values.map(_clean).where((v) => v.isNotEmpty).toSet().toList();
    final raw = {for (final v in list) v: rankWeight(levelOf(list, v)!)};
    final sum = raw.values.fold<double>(0, (a, b) => a + b);
    return {for (final e in raw.entries) e.key: sum == 0 ? 0 : e.value / sum};
  }

  /// 이 순위 단계의 음식이 맞을 때 만족도 (모임): 1순위 1, 2순위 0.85, 그 밖 0.7
  static double fitOfLevel(int level) => switch (level) {
        1 => 1.0,
        2 => 0.85,
        _ => 0.7,
      };

  /// 저장값 [value]로 찾을 카카오 검색어 (앞의 것부터)
  static List<String> searchTerms(String value) {
    final v = _clean(value);
    if (_kindByLabel[v] case final k?) return k.queries;
    if (_groupByName[v] case final g?) return g.queries;
    return ['$v 맛집', v];
  }

  /// 가게(카카오 업종 [categoryName], 이름 [name])가 저장값 [value]에 맞는지.
  /// - 세부: 그 세부의 업종·이름 규칙 (같은 갈래의 다른 종류는 맞지 않는다: 국물요리를 골랐는데 생선구이집은 아님)
  /// - 갈래: 업종·이름에 갈래 말이 있는지 (예전 칩 규칙)
  /// - 직접 적은 음식: 업종·이름에 그 말이 있는지. 한 글자(예: 회)는 다른 말에 섞이기 쉬워서 업종 단계가 똑같을 때만
  static bool matches(String value, String categoryName, String name) {
    final v = _clean(value);
    if (v.isEmpty) return false;
    if (_kindByLabel[v] case final k?) return k.matches(categoryName, name);
    if (_groupByName[v] case final g?) return g.matches(categoryName, name);
    if (v.length == 1) return segmentsOf(categoryName).contains(v);
    return '$categoryName $name'.contains(v);
  }

  /// 고른 값 중 이 가게에 맞는 것 (가장 높은 순위 먼저). 없으면 null
  static String? bestMatch(Iterable<String> values, String categoryName, String name) {
    String? best;
    int? bestLevel;
    final list = values.toList();
    for (final v in list) {
      if (!matches(v, categoryName, name)) continue;
      final level = levelOf(list, v) ?? 99;
      if (bestLevel == null || level < bestLevel) {
        best = v;
        bestLevel = level;
      }
    }
    return best;
  }

  /// 이 가게가 표의 어느 갈래인지 확실한지 (모임 만족도: 다른 음식이 확실하면 0.2, 모르면 0.5)
  static bool isKnownCuisine(String categoryName, String name) => groups.any((g) => g.matches(categoryName, name));

  /// 세부만 고른 갈래 중 이 가게가 그 갈래의 다른 종류인 것이 있는지 (국물요리를 골랐는데 생선구이집).
  /// '아무거나'를 고른 갈래는 이미 맞음이라 보지 않는다.
  static bool sameGroupOther(Iterable<String> values, String categoryName, String name) => values.any((v) {
        if (kind(v) == null) return false;
        return groupOf(v)!.covers(categoryName, name);
      });

  /// 화면에 쓰는 이름 (세부는 갈래를 붙여서: '한식 국물요리')
  static String labelOf(String value) {
    final v = _clean(value);
    final g = _groupOfKind[v];
    return g == null ? v : '${g.name} $v';
  }

  /// 순위 묶음 (화면·AI 문장용): [(1, '한식', [국물요리, 면요리]), (2, '일식', []), (null, '마라탕', [])]
  static List<({int? rank, String name, List<String> kinds})> ranks(Iterable<String> values) {
    final list = normalize(values);
    final out = <({int? rank, String name, List<String> kinds})>[];
    final ranked = rankedGroups(list);
    for (var i = 0; i < ranked.length; i++) {
      final g = ranked[i];
      out.add((rank: i + 1, name: g, kinds: [for (final v in list) if (_groupOfKind[v]?.name == g) v]));
    }
    for (final v in list.where((v) => !isKnown(v))) {
      out.add((rank: null, name: v, kinds: const []));
    }
    return out;
  }

  /// 한 줄 설명: '1순위 한식(국물요리, 면요리) · 2순위 일식 · 마라탕'.
  /// [withRank]가 false면 순위 말 없이 '한식(국물요리, 면요리) · 일식 · 마라탕'. [limit]: 앞의 몇 묶음만
  static String describe(
    Iterable<String> values, {
    bool withRank = true,
    String separator = ' · ',
    int? limit,
  }) =>
      [
        for (final r in ranks(values).take(limit ?? 1 << 20))
          [
            if (withRank && r.rank != null) '${r.rank}순위 ',
            r.name,
            if (r.kinds.isNotEmpty) '(${r.kinds.join(', ')})',
          ].join(),
      ].join(separator);

  /// 화면 목록용 (내 취향 보기 등): ['1순위 한식(국물요리)', '2순위 일식', '마라탕'] ([withRank]가 false면 순위 말 없이)
  static List<String> displayList(Iterable<String> values, {bool withRank = true}) => [
        for (final r in ranks(values))
          [
            if (withRank && r.rank != null) '${r.rank}순위 ',
            r.name,
            if (r.kinds.isNotEmpty) '(${r.kinds.join(', ')})',
          ].join(),
      ];
}
