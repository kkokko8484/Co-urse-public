/// '하고 싶은 활동' 표 (2026-12-03 활동 세분화 A안).
/// reports/활동 카테고리 세분화 안 2026-12-02.md 2장(대분류 11개 · 하위 56개, 공연은 12/02 회의로 뺌)과
/// 화면 시안(그 자리에서 펼치기)을 옮겼다. 설문 칩([ActivityPicker]), 엔진의 검색어·맞는지 판단·닫는 시각·
/// 누구와 맞지 않는 곳, 직접 찾기 칩이 이 표 하나를 쓴다.
///
/// 저장값([CourseFlowData.activities], 내 취향·모임 응답)은 이름 목록이다.
/// - 대분류 이름(예: '운동'): 그 대분류 안에서 알아서 (누구와·시간대에 맞는 하위를 엔진이 고른다)
/// - 하위 이름(예: '클라이밍'): 그 하위만. 같은 대분류의 '알아서'와 함께 들어가지 않는다 ([normalize]).
/// 이름은 모두 서로 다르다 (테스트). 예전 칩(산책·게임·오락 등)은 [migrate]가 옮기고, 엔진은 예전 값도 [resolve]로 알아듣는다.
library;

/// 하위 항목 하나 (예: 운동 > 클라이밍)
class ActivityKind {
  const ActivityKind(
    this.label, {
    required this.queries,
    this.words = const [],
    this.needs = const [],
    this.categories = const [],
    this.except = const [],
    this.hours = 'ooo',
    this.closesFrom = 0,
    this.stay = (45, 90),
    this.badge,
    this.unfitFor = const [],
    this.onlyFor = const [],
    this.strict = false,
    String? noun,
  }) : _noun = noun;

  /// 칩에 쓰는 이름이자 저장값
  final String label;

  /// 카카오 검색어 (앞의 것부터)
  final List<String> queries;

  /// 업종·이름('업종 이름')에 이 낱말이 있으면 이 하위로 본다. [needs]가 있으면 그중 하나도 있어야 한다.
  /// (예: 반지 = '반지' + 공방·클래스·미술,공예. 반지를 파는 귀금속 가게는 아니다)
  final List<String> words;
  final List<String> needs;

  /// 카카오 업종(category_name)에 이 낱말이 있으면 이 하위로 본다 (이름에 '호수'가 든 법무사처럼 이름만 같은 곳을 피하려고)
  final List<String> categories;

  /// 업종·이름에 이 낱말이 있으면 이 하위가 아니다 (예: 사우나의 호텔, 전통시장의 도매)
  final List<String> except;

  /// 낮·저녁·밤에 여는지: o 대부분 엶, p 일부, x 대부분 닫음 (설문에서 그 시간에 x면 칩을 흐리게)
  final String hours;

  /// 엔진에서 이 하위 검색어를 쓰지 않는 시각: 0 늘 씀, 1 저녁(17:30)부터, 2 밤(20:00)부터.
  /// 지금 엔진의 [CourseApiService.activityQueryClosedAt]과 같은 기준이다 (예: 공방 1, 클라이밍·팝업 2).
  final int closesFrom;

  /// 머무는 시간(분): 최소 ~ 최대
  final (int, int) stay;

  /// 칩에 붙이는 작은 표시: 예약 · 해 본 사람 · 드묾 · 잠깐 · 반려견과
  final String? badge;

  /// 이 사람과 함께면 맞지 않는다 (예: 사우나 → 연인·소개팅)
  final List<String> unfitFor;

  /// 이 사람과 함께일 때만 (예: 안마의자카페 → 혼자, 반려견 놀이터 → 반려동물과)
  final List<String> onlyFor;

  /// 이 하위의 검색어 결과는 이 하위에 맞는 곳만 남긴다 (새로 넣은 검색어: 이름만 같은 가게가 섞여 나온다.
  /// 예: '숲길' → '○○숲길점' 편의점, '문구점' → 사무용품점, '아이스링크' → 잠실 백화점·마트)
  final bool strict;

  final String? _noun;

  /// 안내 문장에 쓰는 장소 이름 (예: 스케이트 → 스케이트장: "근처에 스케이트장이 없어서 …")
  String get noun => _noun ?? label;

  /// 10~30분이면 끝나는 것 (셀프사진관·인형뽑기·가챠). 다른 활동도 골랐으면 한 칸은 그 활동에 주고 이것은 '가는 길에 잠깐' 들른다.
  /// 이것만 골랐으면 한 칸으로 넣는다 (2026-12-07 사용자 요청, [ActivityCatalog.slotValues])
  bool get isShort => badge == ActivityCatalog.shortBadge;

  /// 한 번 들어가면 2시간 가까이 있는 것 (찜질방·한복 입기). 활동 칸이 그만큼 길어야 넣는다.
  bool get isLong => stay.$1 >= ActivityCatalog.longMinutes;

  /// 이 장소가 이 하위인지 (카카오 업종 [category], 이름 [name])
  bool matches(String category, String name) {
    final text = '$category $name';
    if (except.any(text.contains)) return false;
    if (categories.any(category.contains)) return true;
    return words.any(text.contains) && (needs.isEmpty || needs.any(text.contains));
  }

  /// [who](누구와)와 함께 가도 되는지
  bool suits(List<String> who) =>
      !who.any(unfitFor.contains) && (onlyFor.isEmpty || who.isEmpty || who.any(onlyFor.contains));
}

/// 대분류 하나 (예: 운동)
class ActivityGroup {
  const ActivityGroup(
    this.name, {
    required this.description,
    required this.kinds,
    required this.anyQueries,
    this.words = const [],
    this.long = false,
  });

  /// 칩에 쓰는 이름이자 저장값 ('알아서')
  final String name;

  /// 펼친 칸에 쓰는 설명 한 줄 (예: '볼링·당구처럼 몸을 쓰는 것')
  final String description;

  final List<ActivityKind> kinds;

  /// '알아서'일 때 검색어. 지금 칩에서 옮긴 대분류(전시·산책·쇼핑·체험·공방·게임·오락·영화)는 예전 검색어 그대로다
  /// (2026-11-25 30개 시나리오로 맞춘 것). 누구와 맞지 않는 하위의 검색어는 [ActivityCatalog.queriesFor]가 뺀다.
  final List<String> anyQueries;

  /// 예전 칩의 판단 낱말 (하위 낱말과 함께 '이 대분류에 맞는 곳인지' 볼 때)
  final List<String> words;

  /// 영화처럼 오래 걸리는 대분류 (하위가 없다)
  final bool long;

  /// 이 장소가 이 대분류 안의 무언가인지
  bool matches(String category, String name) =>
      kinds.any((k) => k.matches(category, name)) || words.any('$category $name'.contains);
}

class ActivityCatalog {
  ActivityCatalog._();

  static const String reserveBadge = '예약';
  static const String skillBadge = '해 본 사람';
  static const String rareBadge = '드묾';
  static const String shortBadge = '잠깐';
  static const String dogBadge = '반려견과';

  /// 칩 표시 설명 (펼친 칸 아래에 그 칸에 있는 표시만)
  static const Map<String, String> badgeLegend = {
    reserveBadge: '예약: 미리 예약하는 곳이 많아요',
    skillBadge: '해 본 사람: 칠 줄 아는 사람끼리',
    rareBadge: '드묾: 근처에 없으면 비슷한 걸로 골라요',
    // 2026-12-07: '잠깐'만 고르면 한 칸으로 넣어서 '가는 길에'가 늘 맞지는 않다 ([slotValues])
    shortBadge: '잠깐: 10~30분이면 끝나요',
    dogBadge: '반려견과: 반려견이 있을 때만',
  };

  /// 오래 걸리는 활동으로 보는 시간(분). 엔진의 [CourseApiService.longActivityMinutes]와 같다.
  static const int longMinutes = 110;

  // 공통 낱말
  static const _craft = ['공방', '클래스', '미술,공예'];
  static const _walkPlace = ['공원', '관광,명소', '도보여행', '여행'];

  static const List<ActivityGroup> groups = [
    // ── 놀이 (예전 '게임·오락'. 볼링은 운동으로) ──
    ActivityGroup(
      '놀이',
      description: '방탈출·보드게임처럼 같이 노는 것',
      anyQueries: ['보드게임카페', '방탈출', '오락실'],
      kinds: [
        // 방탈출·보드게임은 여럿이 하는 놀이라 혼자면 뺀다 (2026-12-07 사용자 의견: 혼자 코스에 보드게임카페 '레드버튼').
        // 하위를 직접 고르면 괜찮다 ([CourseApiService.activityUnfitFor])
        ActivityKind('방탈출',
            queries: ['방탈출'],
            words: ['방탈출', '이스케이프'],
            stay: (70, 90),
            badge: reserveBadge,
            unfitFor: ['혼자'],
            noun: '방탈출 카페'),
        // 머더미스터리·마피아도 보드게임카페 안에서 한다
        ActivityKind('보드게임',
            queries: ['보드게임카페'],
            words: ['보드게임', '보드카페', '머더미스터리'],
            stay: (90, 150),
            unfitFor: ['혼자'],
            noun: '보드게임 카페'),
        ActivityKind('오락실', queries: ['오락실'], words: ['오락실'], stay: (20, 40)),
        ActivityKind('노래방',
            queries: ['코인노래방', '노래방'], words: ['노래방', '노래연습장'], except: ['유흥', '단란'], stay: (30, 60)),
        // 카카오 분류는 '게임방,PC방'이라 지금은 PC방 잡음으로 빠진다 → 이름으로 살린다. 멀티방은 계속 뺀다.
        ActivityKind('플스방',
            queries: ['플스방'],
            words: ['플스', '플레이스테이션', 'PS방', 'PS5', 'PS4'],
            except: ['멀티방'],
            stay: (60, 120),
            unfitFor: ['부모님', '비즈니스 미팅'],
            strict: true),
        // '캡슐토이'로 찾으면 0곳이라 '가챠샵'으로.
        // 안내 문장에는 고른 칩 이름 그대로 쓴다 (2026-12-07: 뽑기방도 찾게 되어 '가챠샵(뽑기천국)'처럼 틀리지 않게)
        ActivityKind('인형뽑기·가챠',
            queries: ['가챠샵', '인형뽑기'],
            words: ['뽑기', '가챠', '캡슐토이'],
            stay: (10, 30),
            badge: shortBadge,
            strict: true),
      ],
    ),
    // ── 운동 (새로) ──
    ActivityGroup(
      '운동',
      description: '볼링·당구처럼 몸을 쓰는 것',
      anyQueries: ['볼링장', '당구장', '탁구장', '클라이밍', '스크린골프', '스크린야구'],
      kinds: [
        ActivityKind('볼링', queries: ['볼링장'], words: ['볼링'], stay: (60, 60), noun: '볼링장'),
        ActivityKind('당구·포켓볼',
            queries: ['당구장', '포켓볼'], words: ['당구', '포켓볼'], stay: (60, 60), strict: true, noun: '당구장'),
        ActivityKind('탁구', queries: ['탁구장'], words: ['탁구'], stay: (30, 60), strict: true, noun: '탁구장'),
        // '볼더링'도 결과가 같다. 첫 체험은 강습 예약
        ActivityKind('클라이밍',
            queries: ['클라이밍'],
            words: ['클라이밍', '볼더링'],
            hours: 'oop',
            closesFrom: 2,
            stay: (90, 120),
            badge: reserveBadge,
            noun: '클라이밍장'),
        ActivityKind('스크린골프',
            queries: ['스크린골프'],
            words: ['스크린골프', '골프존'],
            stay: (60, 120),
            badge: skillBadge,
            unfitFor: ['아이와 함께'],
            strict: true,
            noun: '스크린골프장'),
        ActivityKind('스크린야구',
            queries: ['스크린야구'],
            words: ['스크린야구', '야구연습장', '야구존'],
            stay: (60, 120),
            badge: rareBadge,
            noun: '스크린야구장'),
        ActivityKind('사격·양궁',
            queries: ['사격장', '양궁카페'],
            words: ['사격', '양궁', '궁도'],
            stay: (30, 60),
            badge: rareBadge,
            unfitFor: ['아이와 함께'],
            strict: true,
            noun: '사격장'),
        ActivityKind('스케이트',
            queries: ['아이스링크', '롤러장'],
            words: ['스케이트', '아이스링크', '롤러장'],
            hours: 'oop',
            stay: (60, 90),
            badge: rareBadge,
            strict: true,
            noun: '스케이트장'),
        // '러닝'으로 찾으면 헬스장·러닝화 가게가 나와서 숲길·하천으로 찾는다
        // 한강공원은 강변 길이라 이 하위로 본다 (2026-12-05 한강공원 규칙: 공원·하천 칸이 한강공원으로 바뀐다)
        ActivityKind('러닝·걷기',
            queries: ['숲길', '하천'],
            categories: ['하천', '호수', '도보여행'],
            words: ['숲길', '둘레길', '산책로', '한강공원'],
            needs: _walkPlace,
            hours: 'oop',
            stay: (30, 60),
            strict: true,
            noun: '달리기 좋은 길'),
      ],
    ),
    // ── 만들기 (예전 '체험·공방'. 대분류만 고르면 예전처럼 원데이클래스로 넓게) ──
    ActivityGroup(
      '만들기',
      description: '반지·향수처럼 만들어 가져가는 것 · 대부분 예약',
      anyQueries: ['원데이클래스', '반지공방', '향수공방', '도자기공방'],
      words: ['공방', '클래스'],
      kinds: [
        ActivityKind('반지',
            queries: ['반지공방'], words: ['반지'], needs: _craft, hours: 'opx', closesFrom: 1, stay: (50, 90), noun: '반지 공방'),
        ActivityKind('향수',
            queries: ['향수공방'],
            words: ['향수', '조향', '퍼퓸'],
            needs: [..._craft, '조향'],
            hours: 'opx',
            closesFrom: 1,
            stay: (60, 60),
            noun: '향수 공방'),
        ActivityKind('도자기',
            queries: ['도자기공방'],
            words: ['도자기', '도예', '세라믹', '물레'],
            needs: [..._craft, '도예'],
            hours: 'opx',
            closesFrom: 1,
            stay: (90, 120),
            noun: '도자기 공방'),
        // 목공소(건설자재)는 빼기
        ActivityKind('목공',
            queries: ['목공방'],
            words: ['목공'],
            except: ['목공소', '건설', '목재'],
            hours: 'opx',
            closesFrom: 1,
            stay: (60, 120),
            strict: true,
            noun: '목공방'),
        ActivityKind('캔들·비누',
            queries: ['캔들공방', '비누공방'],
            words: ['캔들', '비누', '향초', '아로마'],
            needs: _craft,
            hours: 'opx',
            closesFrom: 1,
            stay: (60, 90),
            strict: true,
            noun: '캔들 공방'),
        ActivityKind('가죽',
            queries: ['가죽공방'],
            words: ['가죽'],
            needs: [..._craft, '공예'],
            hours: 'opx',
            closesFrom: 1,
            stay: (90, 120),
            strict: true,
            noun: '가죽 공방'),
        // 드로잉카페는 카페로 등록돼 있어서 활동 칸 이름 예외가 있다 (fitsSlot)
        ActivityKind('그림',
            queries: ['드로잉카페', '드로잉클래스'],
            words: ['드로잉', '페인팅', '화실'],
            needs: [..._craft, '카페', '화실', '드로잉'],
            hours: 'oop',
            stay: (90, 120),
            strict: true,
            noun: '드로잉 카페'),
        ActivityKind('뜨개',
            queries: ['뜨개공방'],
            words: ['뜨개', '니트', '자수'],
            needs: [..._craft, '수예'],
            hours: 'opx',
            closesFrom: 1,
            stay: (90, 120),
            strict: true,
            noun: '뜨개 공방'),
      ],
    ),
    // ── 전시 ──
    ActivityGroup(
      '전시',
      description: '미술관·갤러리처럼 둘러보는 것',
      anyQueries: ['전시', '미술관', '갤러리'],
      words: ['전시', '미술관', '갤러리', '박물관'],
      kinds: [
        // '전시회'로는 찾지 않는다 (전시가 결과가 많고 거의 전시관이다)
        ActivityKind('전시·미술관',
            queries: ['전시', '미술관'], words: ['전시', '미술관'], hours: 'opx', closesFrom: 1, stay: (60, 90), noun: '전시장'),
        // 헤어갤러리(미용실)는 빼기
        ActivityKind('갤러리',
            queries: ['갤러리'],
            words: ['갤러리', '화랑'],
            except: ['헤어', '미용'],
            hours: 'oxx',
            closesFrom: 1,
            stay: (20, 40)),
        ActivityKind('박물관', queries: ['박물관'], words: ['박물관', '기념관'], hours: 'opx', closesFrom: 1, stay: (60, 120)),
        ActivityKind('미디어아트',
            queries: ['미디어아트'],
            words: ['미디어아트', '미디어 아트', '몰입형'],
            hours: 'opx',
            closesFrom: 1,
            stay: (60, 60),
            noun: '미디어아트 전시'),
        ActivityKind('과학·체험관',
            queries: ['체험관', '과학관'], words: ['체험관', '과학관'], hours: 'oxx', closesFrom: 1, stay: (60, 120), noun: '체험관'),
      ],
    ),
    // ── 영화 (12/02 회의: 공연은 예매가 따로 필요해서 뺐다. 하위 칩은 없다) ──
    ActivityGroup(
      '영화',
      description: '',
      anyQueries: ['영화관'],
      // '극장'은 연극극장이 걸려서 넣지 않는다
      words: ['영화관', '시네마', 'CGV', '메가박스'],
      long: true,
      kinds: [],
    ),
    // ── 구경·쇼핑 (예전 '쇼핑') ──
    ActivityGroup(
      '구경·쇼핑',
      description: '팝업·소품샵처럼 구경하는 것',
      anyQueries: ['백화점', '복합쇼핑몰', '소품샵', '팝업스토어', '아울렛'],
      words: ['백화점', '쇼핑', '아울렛', '상설할인', '소품', '팝업', '인테리어장식'],
      kinds: [
        ActivityKind('팝업',
            queries: ['팝업스토어'], words: ['팝업'], hours: 'opx', closesFrom: 2, stay: (20, 60), noun: '팝업 스토어'),
        ActivityKind('소품샵',
            queries: ['소품샵'], words: ['소품', '인테리어장식'], hours: 'opx', closesFrom: 2, stay: (20, 40)),
        // 디자인문구만 쓴다 (사무용품점은 잡음)
        ActivityKind('문구·굿즈',
            queries: ['문구점'], words: ['디자인문구', '굿즈'], hours: 'oop', stay: (20, 40), strict: true, noun: '문구점'),
        ActivityKind('백화점·쇼핑몰',
            queries: ['백화점', '복합쇼핑몰', '아울렛'],
            words: ['백화점', '쇼핑몰', '아울렛', '상설할인'],
            hours: 'opx',
            stay: (60, 120),
            noun: '백화점'),
        // 도매시장(방산·건어물)과 야시장(행사)은 빼기
        ActivityKind('전통시장',
            queries: ['전통시장'],
            categories: ['시장'],
            words: ['전통시장'],
            except: ['도매', '건어물', '지류', '야시장', '마르쉐', '방산'],
            hours: 'opx',
            closesFrom: 2,
            stay: (40, 60),
            strict: true),
      ],
    ),
    // ── 산책·명소 (예전 '산책'·'야경') ──
    ActivityGroup(
      '산책·명소',
      description: '거리·공원·야경처럼 걷는 것',
      anyQueries: ['가볼만한곳', '공원', '산책로'],
      words: ['공원', '산책', '숲', '정원', '둘레길', '테마거리', '도보', '하천', '호수', '한강'],
      kinds: [
        // 먹자골목·카페거리·명예도로는 엔진이 뺀다. 벽화마을도 여기
        ActivityKind('이름난 거리',
            queries: ['가볼만한곳'],
            categories: ['테마거리'],
            words: ['벽화마을'],
            hours: 'oop',
            stay: (30, 60)),
        // 종로·을지로·혜화에만 있다. 휴궁일이 있다
        ActivityKind('궁·한옥·성곽',
            queries: ['고궁', '한옥마을', '성곽길'],
            categories: ['고궁', '한옥마을', '서울한양도성', '성곽'],
            words: ['한옥마을', '한양도성', '성곽'],
            hours: 'opx',
            closesFrom: 1,
            stay: (60, 120),
            badge: rareBadge,
            noun: '궁·한옥마을'),
        // 작은 공원(어린이공원·소공원)은 엔진이 뒤로 보낸다.
        // 2026-12-07 '큰 공원' → '한강·큰 공원' (바뀐 설문 반영 확인 8절·결정 B): 고른 거리 안 한강공원을 활동 후보에 직접 넣는다
        // (카카오 '공원' 검색은 어린이·근린공원만 돌려준다). 예전 답 '큰 공원'은 [legacyNames]로 옮긴다. 안내 문장에는 '큰 공원'
        ActivityKind('한강·큰 공원', queries: ['공원'], categories: ['공원'], hours: 'opp', stay: (40, 90), noun: '큰 공원'),
        // '한강공원'·'둘레길'·'등산로' 검색은 잡음이 나오거나 0곳. '호수'는 이름만 호수인 가게가 많아서 업종으로만
        // (검색어로는 안 쓰지만 한강공원은 강변 길이라 이 하위로 본다: 2026-12-05 한강공원 규칙)
        ActivityKind('숲길·하천·호수',
            queries: ['숲길', '하천', '호수'],
            categories: ['하천', '호수', '도보여행'],
            words: ['숲길', '둘레길', '산책로', '한강공원'],
            needs: _walkPlace,
            hours: 'oop',
            stay: (30, 60),
            strict: true,
            noun: '걷기 좋은 길'),
        // 예전 '야경' 칩: '야경'은 카카오 결과가 없어서 전망대와 이름난 명소(가볼만한곳)로 찾는다
        ActivityKind('전망대·야경',
            queries: ['전망대', '가볼만한곳'],
            words: ['전망대', '야경', '루프탑', '한강', '호수', '타워', '스카이', '한양도성'],
            stay: (40, 60),
            badge: rareBadge,
            noun: '전망대'),
        // '식물원'으로 찾으면 김밥집이 섞인다
        ActivityKind('수목원·식물원',
            queries: ['수목원'],
            categories: ['수목원', '식물원'],
            words: ['수목원', '식물원', '식물관'],
            hours: 'opx',
            closesFrom: 1,
            stay: (60, 90),
            badge: rareBadge,
            strict: true,
            noun: '수목원'),
      ],
    ),
    // ── 책·음악 (예전 '독서'. 북카페는 카페 칸에 둔다) ──
    ActivityGroup(
      '책·음악',
      description: '서점·레코드샵처럼 천천히 고르는 것',
      anyQueries: ['서점', '독립서점', '레코드샵'],
      words: ['서점', '책방', '도서관'],
      kinds: [
        ActivityKind('서점', queries: ['서점'], words: ['서점', '책방'], except: ['종교', '기독교'], hours: 'oop', stay: (30, 60)),
        ActivityKind('독립서점', queries: ['독립서점'], words: ['독립서점'], hours: 'oop', stay: (30, 60)),
        ActivityKind('레코드샵',
            queries: ['레코드샵'], words: ['레코드', '음반'], hours: 'oop', closesFrom: 2, stay: (20, 40)),
        // 대화를 못 해서 소개팅에는 맞지 않다. '청음카페'로는 0곳
        ActivityKind('음악감상실',
            queries: ['음악감상실'],
            words: ['음악감상', '감상실', '청음'],
            hours: 'oop',
            stay: (60, 60),
            unfitFor: ['소개팅'],
            strict: true),
      ],
    ),
    // ── 동물 (새로. 라쿤·미어캣 같은 야생동물 카페와 실내동물원은 엔진이 뺀다) ──
    ActivityGroup(
      '동물',
      description: '고양이·강아지와 노는 것',
      anyQueries: ['고양이카페', '애견카페', '아쿠아리움'],
      kinds: [
        // 반려동물(강아지)과 함께면 고양이카페·아쿠아리움에는 못 들어간다 (2026-12-03 실측: 망원 반려동물과 동물에 고양이카페 7곳)
        ActivityKind('고양이카페',
            queries: ['고양이카페'],
            words: ['고양이', '캣카페'],
            needs: ['카페'],
            hours: 'oox',
            stay: (60, 90),
            unfitFor: ['반려동물과']),
        ActivityKind('강아지카페',
            queries: ['애견카페'], words: ['애견카페', '강아지카페', '애견 카페', '강아지 카페'], hours: 'oox', stay: (60, 90)),
        // 잠실·삼성에만 있다. 관상어 가게(○○아쿠아리움)는 빼기
        ActivityKind('아쿠아리움',
            queries: ['아쿠아리움'],
            words: ['아쿠아리움', '수족관'],
            except: ['관상어', '열대어', '수족관용품', '물고기'],
            hours: 'opx',
            closesFrom: 2,
            stay: (60, 120),
            badge: rareBadge,
            unfitFor: ['반려동물과'],
            strict: true),
        ActivityKind('반려견 놀이터',
            queries: ['반려견놀이터'],
            words: ['반려견놀이터', '애견놀이터', '반려견 놀이터', '애견 놀이터'],
            except: ['유치원', '호텔'],
            hours: 'opx',
            closesFrom: 1,
            stay: (30, 60),
            badge: dogBadge,
            onlyFor: ['반려동물과'],
            strict: true),
      ],
    ),
    // ── 이색 체험 (새로) ──
    ActivityGroup(
      '이색 체험',
      description: '타로·한복처럼 색다른 것',
      anyQueries: ['타로카페', '퍼스널컬러', '한복대여'],
      kinds: [
        // '타로'로만 찾으면 철학원이 나온다
        ActivityKind('사주·타로',
            queries: ['타로카페', '사주카페'], words: ['타로', '사주'], hours: 'oop', stay: (30, 60), unfitFor: ['아이와 함께'], noun: '타로 카페'),
        // 분류는 컨설팅·미용실이 섞여서(지금은 잡음으로 빠진다) 이름으로
        ActivityKind('퍼스널컬러',
            queries: ['퍼스널컬러'],
            words: ['퍼스널컬러', '퍼스널 컬러'],
            hours: 'opx',
            closesFrom: 2,
            stay: (60, 120),
            badge: reserveBadge,
            strict: true,
            noun: '퍼스널컬러 진단'),
        // 종로·을지로에 몰려 있다. 한복을 입으면 고궁이 무료라 궁 산책과 한 칸으로
        ActivityKind('한복 입기',
            queries: ['한복대여'],
            categories: ['한복대여'],
            words: ['한복대여', '한복 대여'],
            hours: 'oxx',
            closesFrom: 1,
            stay: (120, 180),
            strict: true,
            noun: '한복 대여점'),
        // 10~20분이면 끝나서 한 칸 후보에서는 계속 빼고 '가는 길에' 한 줄로
        ActivityKind('셀프사진관',
            queries: ['셀프사진관'],
            words: ['즉석사진', '셀프사진', '셀프 사진', '인생네컷', '포토이즘', '하루필름', '포토그레이', '셀프포토'],
            stay: (10, 20),
            badge: shortBadge),
      ],
    ),
    // ── 쉼 (새로) ──
    ActivityGroup(
      '쉼',
      description: '찜질방·만화카페처럼 쉬는 것',
      anyQueries: ['만화카페', '찜질방', '사우나', '수면카페'],
      kinds: [
        // 길어서 약속이 길 때만
        ActivityKind('찜질방',
            queries: ['찜질방'], words: ['찜질'], stay: (120, 240), unfitFor: ['소개팅', '비즈니스 미팅'], strict: true),
        // 남녀가 따로라서 연인·소개팅에는 빼기, 호텔·모텔 사우나도 빼기
        ActivityKind('사우나',
            queries: ['사우나'],
            words: ['사우나', '목욕탕'],
            except: ['호텔', '모텔'],
            stay: (60, 120),
            unfitFor: ['연인', '소개팅'],
            strict: true),
        ActivityKind('만화카페', queries: ['만화카페'], words: ['만화카페', '만화방'], stay: (90, 180)),
        // 혼자일 때만
        ActivityKind('안마의자카페',
            queries: ['수면카페'],
            words: ['안마', '수면'],
            needs: ['카페'],
            stay: (30, 60),
            onlyFor: ['혼자'],
            strict: true,
            noun: '안마의자 카페'),
      ],
    ),
  ];

  /// 설문 칩 순서의 대분류 이름 11개
  static final List<String> groupNames = [for (final g in groups) g.name];

  /// 예전 칩 → 새 이름 (reports/활동 카테고리 세분화 안 5.6). 판단 낱말에 있던 볼링은 운동, 만화카페는 쉼으로 갔다.
  static const Map<String, String> legacyNames = {
    '산책': '산책·명소',
    '쇼핑': '구경·쇼핑',
    '체험·공방': '만들기',
    '게임·오락': '놀이',
    '야경': '전망대·야경',
    '독서': '책·음악',
    '공연·영화': '영화',
    // 2026-12-07 하위 이름 바꿈 (바뀐 설문 반영 확인 8절)
    '큰 공원': '한강·큰 공원',
  };

  static final Map<String, ActivityGroup> _groupByName = {for (final g in groups) g.name: g};
  static final Map<String, ActivityKind> _kindByLabel = {
    for (final g in groups)
      for (final k in g.kinds) k.label: k,
  };
  static final Map<String, ActivityGroup> _groupOfKind = {
    for (final g in groups)
      for (final k in g.kinds) k.label: g,
  };

  /// 검색어 → 그 검색어를 쓰는 하위들
  static final Map<String, List<ActivityKind>> _kindsByQuery = () {
    final map = <String, List<ActivityKind>>{};
    for (final g in groups) {
      for (final k in g.kinds) {
        for (final q in k.queries) {
          (map[q] ??= []).add(k);
        }
      }
    }
    return map;
  }();

  /// 저장값 [value]의 지금 이름 (예전 칩이면 옮긴 이름). 표에 없는 값이면 null.
  static String? resolve(String value) {
    final v = legacyNames[value.trim()] ?? value.trim();
    return _groupByName.containsKey(v) || _kindByLabel.containsKey(v) ? v : null;
  }

  /// 대분류 이름인지 ('알아서')
  static bool isGroup(String value) => _groupByName.containsKey(resolve(value));

  /// 하위 항목 (대분류·표에 없는 값이면 null)
  static ActivityKind? kind(String value) => _kindByLabel[resolve(value)];

  /// 이 값이 속한 대분류 (대분류면 그 자신)
  static ActivityGroup? groupOf(String value) {
    final v = resolve(value);
    if (v == null) return null;
    return _groupByName[v] ?? _groupOfKind[v];
  }

  /// 대분류 이름으로 찾기
  static ActivityGroup? group(String name) => _groupByName[name];

  /// 저장값을 지금 표에 맞게: 예전 칩은 옮기고, 표에 없는 값은 버리고, 하위를 고른 대분류의 '알아서'는 뺀다.
  /// (내 취향·모임 응답·저장한 코스를 읽을 때, 설문 칩을 처음 채울 때)
  static List<String> migrate(Iterable<String> values) => normalize([
        for (final v in values)
          if (resolve(v) case final name?) name,
      ]);

  /// 같은 이름은 한 번만, 하위를 고른 대분류의 '알아서'(대분류 이름)는 뺀다. 순서는 그대로.
  static List<String> normalize(Iterable<String> values) {
    final list = values.toSet().toList();
    final withKinds = {for (final v in list) if (_groupOfKind[v] case final g?) g.name};
    return list.where((v) => !withKinds.contains(v)).toList();
  }

  /// 저장값 [value]로 찾을 카카오 검색어. [who]: 누구와 (맞지 않는 하위의 검색어는 뺀다).
  /// - 하위: 그 하위의 검색어. '잠깐' 하위(셀프사진관·인형뽑기·가챠)도 고른 그대로 찾는다
  ///   (2026-12-07 사용자 요청: 고른 취향을 대분류로 바꾸지 않는다. 전에는 인형뽑기·가챠를 고르면 놀이 검색어로 보드게임카페를 찾았다)
  /// - 대분류: '알아서' 검색어 (반려동물과 함께면 반려견 놀이터처럼 그 사람에게만 맞는 하위를 앞에)
  /// - 표에 없는 값: 빈 목록
  static List<String> queriesFor(String value, {List<String> who = const []}) {
    final k = kind(value);
    if (k != null) return k.queries;
    final g = groupOf(value);
    if (g == null) return const [];
    return _anyQueries(g, who);
  }

  /// 활동 칸에서 지킬 값 (고른 순서, 같은 것은 한 번). 고른 것을 다른 것(대분류 등)으로 바꾸지 않는다 (2026-12-07 사용자 요청).
  /// '잠깐' 하위(셀프사진관·인형뽑기·가챠)는 10~30분이면 끝나서, 다른 활동도 골랐으면 한 칸은 그 활동으로 채우고
  /// '잠깐' 하위는 가는 길에 들를 곳으로 따로 알린다 ([CourseApiService.quickStopNotices]). '잠깐' 하위만 골랐으면 그것으로 한 칸을 채운다.
  /// 예: [인형뽑기·가챠] → [인형뽑기·가챠], [셀프사진관, 사주·타로] → [사주·타로], [셀프사진관, 인형뽑기·가챠] → 그대로
  static List<String> slotValues(Iterable<String> values) {
    final list = values.toSet().toList();
    final full = [for (final v in list) if (!(kind(v)?.isShort ?? false)) v];
    return full.isNotEmpty ? full : list;
  }

  /// 날씨(비·눈 등)로 실내에서 찾을 때 들어갈 수 없는 야외 활동인지 (산책·명소, 러닝·걷기). 코스 안내가 날씨 줄로 알린다.
  static bool isOutdoorChoice(String value) {
    final r = resolve(value);
    return r == '러닝·걷기' || groupOf(value)?.name == '산책·명소';
  }

  /// 저장값 → 맞는지 볼 업종·이름 낱말 (모임 만족도처럼 '업종 이름'에 낱말이 들어 있는지만 볼 때. 예전 칩 이름도 들어 있다)
  /// 하위의 [ActivityKind.needs]·[ActivityKind.except]는 빠져서 [matchesValue]보다 넓다.
  static final Map<String, List<String>> wordMap = () {
    List<String> kindWords(ActivityKind k) => {...k.words, ...k.categories}.toList();
    final map = <String, List<String>>{
      for (final g in groups) g.name: {...g.words, for (final k in g.kinds) ...kindWords(k)}.toList(),
      for (final g in groups)
        for (final k in g.kinds) k.label: kindWords(k),
    };
    for (final e in legacyNames.entries) {
      map[e.key] = map[e.value]!;
    }
    return Map<String, List<String>>.unmodifiable(map);
  }();

  /// [kindLabel]을 근처에서 못 찾을 때 대신 찾을 같은 대분류의 검색어 (그 하위의 검색어는 빼고, [take]개까지)
  static List<String> fallbackQueries(String kindLabel, {List<String> who = const [], int take = 2}) {
    final k = kind(kindLabel);
    final g = groupOf(kindLabel);
    if (k == null || g == null) return const [];
    return _anyQueries(g, who).where((q) => !k.queries.contains(q)).take(take).toList();
  }

  static List<String> _anyQueries(ActivityGroup g, List<String> who) {
    bool fits(String q) {
      final owners = (_kindsByQuery[q] ?? const <ActivityKind>[]).where((k) => g.kinds.contains(k));
      return owners.isEmpty || owners.any((k) => !k.isShort && k.suits(who));
    }

    return {
      // 그 사람에게만 맞는 하위(반려견 놀이터·안마의자카페)는 함께일 때 앞에
      for (final k in g.kinds)
        if (k.onlyFor.isNotEmpty && who.any(k.onlyFor.contains)) k.queries.first,
      ...g.anyQueries.where(fits),
    }.toList();
  }

  /// 검색어 [query]가 고른 활동([values]) 중 하나를 찾는 말인지 (2026-12-07 규칙 다시 짜기: AI 기획 검색어 거르기).
  /// 그 활동의 검색어이거나, 그 활동의 업종·이름 낱말이 들어 있으면 맞다. 예: 책·음악 → '서점' 맞음, '보드게임카페' 아님
  static bool queryFits(String query, Iterable<String> values) => values.any((v) {
        if (queriesFor(v).contains(query) || matchesValue(v, '', query)) return true;
        final k = kind(v);
        final g = groupOf(v);
        if (k != null && k.queries.contains(query)) return true;
        if (g != null && g.kinds.any((x) => x.queries.contains(query))) return true;
        return (wordMap[v] ?? const <String>[]).any((w) => w.length >= 2 && query.contains(w));
      });

  /// 장소(업종 [category], 이름 [name])가 저장값 [value]에 맞는지. 대분류면 그 안의 하위 중 하나이거나 예전 칩 낱말.
  static bool matchesValue(String value, String category, String name) {
    final k = kind(value);
    if (k != null) return k.matches(category, name);
    return groupOf(value)?.matches(category, name) ?? false;
  }

  /// 이 장소에 맞는 하위들 (여러 개일 수 있다. 예: 하천은 숲길·하천·호수이자 러닝·걷기)
  static List<ActivityKind> kindsOf(String category, String name) => [
        for (final g in groups)
          for (final k in g.kinds)
            if (k.matches(category, name)) k,
      ];

  /// 이 장소가 [who]와 함께 가도 되는 하위인지 (맞는 하위 중 하나라도 맞지 않으면 false. 예: 연인과 사우나)
  static bool suitsPlace(String category, String name, List<String> who) =>
      kindsOf(category, name).every((k) => k.suits(who));

  /// [values]에서 하위를 직접 고른 것 중 이 장소에 맞는 것이 있는지 (대분류 '알아서'는 세지 않는다)
  static bool picksKindOf(Iterable<String> values, String category, String name) =>
      values.any((v) => kind(v)?.matches(category, name) ?? false);

  /// [values]가 대분류 [groupName]의 무언가를 골랐는지 ('알아서'든 하위든)
  static bool picksGroup(Iterable<String> values, String groupName) =>
      values.any((v) => groupOf(v)?.name == groupName);

  static const _natureKinds = {'한강·큰 공원', '숲길·하천·호수', '러닝·걷기', '수목원·식물원'};

  /// 공원·숲길을 바란 것인지 (산책·명소 '알아서', 한강·큰 공원·숲길·러닝·수목원). 예전 '산책' 칩과 같다.
  static bool wantsNature(Iterable<String> values) => values.any((v) {
        final r = resolve(v);
        return r == '산책·명소' || _natureKinds.contains(r);
      });

  /// 이 값이 '걷기'를 고른 것인지. 작은 동네 공원은 이것을 채운 곳으로 치지 않는다 (2026-11-25 시나리오 G05)
  static bool isWalkChoice(String value) => wantsNature([value]);

  /// 활동 칸에 만화카페(와 북카페)를 넣어도 되는지 (쉼 '알아서'나 만화카페를 골랐을 때. 예전 '독서' 칩 대신)
  static bool allowsReadingCafe(Iterable<String> values) => values.any((v) {
        final r = resolve(v);
        return r == '쉼' || r == '만화카페';
      });

  /// 고른 것 중 오래 걸리는 것의 이름 (영화, 찜질방, 한복 입기). 없으면 빈 목록.
  static List<String> longChoices(Iterable<String> values) => [
        for (final v in values.toSet())
          if (resolve(v) case final r?)
            if ((_groupByName[r]?.long ?? false) || (_kindByLabel[r]?.isLong ?? false)) r,
      ];

  /// 이 검색어로 찾는 곳이 오래 걸리는 곳인지 (영화관·찜질방·한복대여)
  static bool isLongQuery(String query) =>
      groups.any((g) => g.long && g.anyQueries.contains(query)) ||
      (_kindsByQuery[query]?.any((k) => k.isLong) ?? false);

  /// 이 장소가 오래 걸리는 하위인지 (찜질방·한복 대여점. 영화관은 엔진이 따로 본다)
  static bool isLongPlace(String category, String name) => kindsOf(category, name).any((k) => k.isLong);

  /// 고른 것 중 '잠깐' 하위 (가는 길에 들를 곳: 셀프사진관·인형뽑기·가챠)
  static List<ActivityKind> shortKinds(Iterable<String> values) => [
        for (final v in values.toSet())
          if (kind(v) case final k? when k.isShort) k,
      ];

  /// 검색어 [query]가 [at]에 대부분 닫는 하위의 것인지 (하위마다 [ActivityKind.closesFrom]. 표에 없는 검색어는 false)
  /// 저녁 17:30부터, 밤 20:00부터, 새벽(6시 전)은 둘 다 (엔진의 activityQueryClosedAt과 같은 시각)
  static bool queryClosedAt(String query, DateTime at) {
    final owners = _kindsByQuery[query.trim()];
    if (owners == null || owners.isEmpty) return false;
    final m = at.hour * 60 + at.minute;
    final level = m < 6 * 60 || m >= 20 * 60 ? 2 : (m >= 17 * 60 + 30 ? 1 : 0);
    // 여러 하위가 같은 검색어를 쓰면 모두 닫을 때만
    return owners.every((k) => k.closesFrom != 0 && level >= k.closesFrom);
  }

  /// 활동 시각의 시간대: 0 낮(17:30 전), 1 저녁(17:30~21:00), 2 밤(21:00~, 새벽 6시 전).
  /// 엔진의 활동 검색어 시간대(CourseApiService.activityBand)와 같다.
  static int bandAt(DateTime at) {
    final m = at.hour * 60 + at.minute;
    if (m < 6 * 60 || m >= 21 * 60) return 2;
    if (m >= 17 * 60 + 30) return 1;
    return 0;
  }

  /// 설문 칩을 흐리게 할지: 활동 시간대 [band](0 낮, 1 저녁, 2 밤)에 대부분 닫는 하위
  static bool closedInBand(ActivityKind kind, int band) =>
      band >= 0 && band < kind.hours.length && kind.hours[band] == 'x';

  /// 이 검색어 결과에서 [category]·[name]인 곳을 남길지. [ActivityKind.strict] 하위의 검색어면 그 하위에 맞는 곳만.
  static bool keepsQueryResult(String query, String category, String name) {
    final owners = _kindsByQuery[query.trim()];
    if (owners == null || owners.any((k) => !k.strict)) return true;
    return owners.any((k) => k.matches(category, name));
  }

  /// 활동 칸 잡음 업종([noiseWord], 엔진의 _activityNoiseCategories)인데도 남길 곳 (reports 5.4)
  /// - 플스방: '게임방,PC방' 업종이지만 이름에 플스·PS·플레이스테이션 (멀티방은 계속 뺀다)
  /// - 퍼스널컬러: '미용'·'전문대행' 업종이지만 이름에 퍼스널컬러
  /// - 문구·굿즈: '문구,사무용품' 업종 중 '디자인문구'
  static bool liftsNoise(String noiseWord, List<String> segments, String name) => switch (noiseWord) {
        'PC방' => RegExp(r'플스|플레이스테이션|PS[0-9방]', caseSensitive: false).hasMatch(name) && !name.contains('멀티방'),
        '미용' || '전문대행' => name.contains('퍼스널컬러') || name.contains('퍼스널 컬러'),
        '사무용품' => segments.contains('디자인문구'),
        _ => false,
      };

  /// AI에게 보낼 '하고 싶은 활동' 한 줄 (예: "운동 중 아무거나, 클라이밍, 영화")
  static String describe(Iterable<String> values) => [
        for (final v in values)
          if (resolve(v) case final r?) (_groupByName[r]?.kinds.isNotEmpty ?? false) ? '$r 중 아무거나' : r,
      ].join(', ');
}
