import '../models/models.dart';

/// 이름을 지을 때 보는 코스 장소 하나:
/// 칸(식사·카페·디저트·활동·술집), 업종이 맨 앞에 오는 정보("음식점 > 한식 > 한정식 · 주소 · 거리"), 시간("19:45 ~ 22:00")
typedef TitleStop = ({String category, String info, String timeRange});

/// 코스 이름 기본값 (2026-11-25 바꿈). 코스에 들어간 장소의 느낌으로 한 줄을 만든다.
/// 형태: "[느낌 말]와 [느낌 말]로 채운 [상황 또는 시간대]"
/// 예: "카페와 야경으로 채운 저녁", "한정식, 디저트, 산책으로 채운 저녁", "파스타와 와인으로 채운 기념일"
/// 만날 곳 이름은 넣지 않는다 (사용자 의견: "배화여대에서 혼자 보내는 저녁"이면 코스에 배화여대가 들어가는 것 같다).
/// 장소를 고치면 그 자리에서 다시 짓는다 ([afterEdit]). AI가 실패해도 같은 형식이고, 이름은 화면에서 눌러서 고칠 수 있다.
class CourseTitle {
  CourseTitle._();

  /// 한 줄에 들어가는 길이
  static const int maxLength = 20;

  /// 상황 → 끝말. 없으면(평소처럼 편하게·오랜만의 만남·기타) 시간대를 쓴다 (연인·소개팅이면 '데이트', [_end]).
  /// 2026-12-03 상황 목록을 바꿨다: 축하할 날은 적은 말이 생일·기념일이면 그 말을 쓴다.
  static const _situationEnd = <String, String>{
    '축하할 날': '특별한 날',
    '신나게 놀기': '신나는 하루',
    '여유롭게 쉬기': '힐링 타임',
  };

  /// 연인·소개팅이면 끝말을 '데이트'로 쓰는 상황 (예전 '데이트'·'일상 데이트'가 여기로 옮겨졌다)
  static const _dateSituations = {'평소처럼 편하게', '오랜만의 만남'};

  /// 업종(카카오 분류의 마지막 칸) → 제목에 쓸 느낌 말. 앞에서부터 먼저 맞는 것을 쓴다.
  /// 순서 주의: 보드게임카페·방탈출카페·북카페가 '카페'로, 놀이공원이 '산책'으로 가지 않게 긴 말을 먼저 둔다.
  static const _kindWords = <(String, String)>[
    // 식사
    ('한정식', '한정식'), ('육류', '고기'), ('고기', '고기'), ('갈비', '갈비'), ('삼겹', '삼겹살'),
    ('곱창', '곱창'), ('족발', '족발'), ('보쌈', '보쌈'), ('해물', '해산물'), ('생선', '해산물'),
    ('참치', '참치회'), ('초밥', '초밥'), ('스시', '초밥'), ('돈까스', '돈카츠'), ('돈가스', '돈카츠'),
    ('라면', '라멘'), ('우동', '우동'), ('샤브', '샤브샤브'), ('이탈리안', '파스타'), ('파스타', '파스타'),
    ('피자', '피자'), ('스테이크', '스테이크'), ('햄버거', '버거'), ('프랑스', '프렌치'), ('멕시칸', '타코'),
    ('베트남', '쌀국수'), ('태국', '태국 음식'), ('인도', '커리'), ('국밥', '국밥'), ('냉면', '냉면'),
    ('칼국수', '칼국수'), ('국수', '국수'), ('찌개', '찌개'), ('전골', '전골'), ('설렁탕', '설렁탕'),
    ('곰탕', '곰탕'), ('감자탕', '감자탕'), ('삼계탕', '삼계탕'), ('닭', '닭요리'), ('치킨', '치킨'),
    ('분식', '분식'), ('떡볶이', '떡볶이'), ('샐러드', '샐러드'), ('브런치', '브런치'), ('뷔페', '뷔페'),
    ('패스트푸드', '버거'), ('중국', '중식'), ('중식', '중식'), ('일식', '일식'), ('양식', '양식'), ('한식', '한식'),
    // 놀거리 (카페가 붙은 업종이 많아서 카페보다 먼저)
    ('카페거리', '카페거리 산책'), ('방탈출', '방탈출'), ('보드', '보드게임'), ('만화', '만화카페'), ('오락', '오락실'), ('볼링', '볼링'),
    ('당구', '당구'), ('노래', '노래방'), ('영화', '영화'), ('공연', '공연'), ('극장', '공연'),
    // 2026-12-03 활동 세분화(lib/data/activity_catalog.dart)의 새 하위. 테마카페(사주·고양이·애견)가 있어서 카페보다 먼저.
    // 공방은 '미술,공예'까지 거슬러 올라가 '전시'가 되지 않게 종류 칸(도자기·목공예·가죽공예·수예)에서 먼저 잡는다.
    ('클라이밍', '클라이밍'), ('탁구', '탁구'), ('스크린골프', '스크린골프'), ('골프', '골프'), ('야구', '스크린야구'),
    ('사격', '사격'), ('궁도', '양궁'), ('스케이트', '스케이트'), ('게임방', '게임'), ('캡슐토이', '가챠'), ('뽑기', '인형뽑기'),
    ('사주', '타로'), ('고양이', '고양이카페'), ('애견카페', '강아지카페'), ('반려견', '반려견 놀이터'), ('사우나', '사우나'),
    ('레코드', 'LP 구경'), ('음반', 'LP 구경'), ('감상실', '음악 감상'), ('디자인문구', '문구 구경'), ('한복', '한복 나들이'),
    ('도자기', '도자기 공방'), ('목공', '목공 체험'), ('가죽', '가죽 공방'), ('수예', '뜨개'),
    ('하천', '물길 산책'), ('호수', '호수 산책'), ('도보여행', '산책'),
    // 카페·디저트
    ('디저트', '디저트'), ('베이커리', '빵'), ('제과', '빵'), ('도넛', '도넛'), ('아이스크림', '아이스크림'),
    ('와플', '와플'), ('북카페', '북카페'), ('찻집', '차'), ('전통차', '차'), ('커피', '커피'), ('카페', '카페'),
    // 활동
    ('놀이공원', '놀이공원'), ('테마파크', '테마파크'), ('공원', '산책'), ('산책', '산책'), ('둘레길', '산책'),
    ('고궁', '고궁 산책'), ('유적', '명소 산책'), ('관광', '명소 산책'), ('명소', '명소 산책'),
    ('거리', '거리 산책'), ('골목', '골목 산책'), ('미술', '전시'), ('갤러리', '전시'), ('전시', '전시'),
    ('박물관', '박물관'), ('공방', '공방 체험'), ('클래스', '원데이클래스'), ('체험', '체험'),
    ('백화점', '쇼핑'), ('쇼핑', '쇼핑'), ('아울렛', '쇼핑'), ('팝업', '팝업스토어'), ('소품', '소품샵 구경'),
    ('시장', '시장 구경'), ('서점', '책'), ('책방', '책'), ('도서관', '책'), ('사진', '사진 찍기'),
    ('찜질', '찜질방'), ('스파', '스파'), ('아쿠아', '아쿠아리움'), ('수족관', '수족관'), ('동물원', '동물원'),
    ('식물원', '식물원'), ('수목원', '수목원'), ('과학관', '과학관'), ('기념관', '기념관'),
    // 술집
    ('와인', '와인'), ('칵테일', '칵테일'), ('이자카야', '이자카야'), ('일본식주점', '이자카야'),
    ('포장마차', '포차'), ('포차', '포차'), ('호프', '맥주'), ('맥주', '맥주'), ('막걸리', '막걸리'),
    ('전통주', '전통주'), ('주점', '한잔'), ('술집', '한잔'),
  ];

  /// 업종 이름이 이것과 똑같을 때만 (다른 말 안에 흔히 들어 있는 짧은 말)
  static const _exactWords = <String, String>{'회': '회', '궁': '고궁 산책', '바': '칵테일'};

  /// 업종을 모를 때 칸마다 쓰는 말
  static const _slotWords = <String, String>{
    '식사': '맛집',
    '카페': '카페',
    '디저트': '디저트',
    '활동': '나들이',
    '술집': '한잔',
  };

  /// 코스 이름. 장소가 없으면 "저녁 코스"처럼 짧게.
  static String build(CourseFlowData data, List<TitleStop> stops) {
    final words = <String>[];
    for (final stop in stops) {
      final word = feelWord(stop, hour: _startHour(stop.timeRange) ?? data.startTime.hour);
      if (!words.contains(word)) words.add(word);
    }

    final end = _end(data);
    final plainEnd = _end(data, weekend: false);
    if (words.isEmpty) return '$plainEnd 코스';

    String filled(String endWord) => switch (words.length) {
          1 => '${_ro(words.first)} 채운 $endWord',
          2 => '${_wa(words.first)} ${_ro(words.last)} 채운 $endWord',
          _ => '${words.sublist(0, words.length - 1).join(', ')}, ${_ro(words.last)} 채운 $endWord',
        };

    // 길면 '주말'을 빼고 → 가운뎃점으로 잇고 → 끝말 대신 '코스' → 앞의 두 곳만
    final tries = [
      filled(end),
      filled(plainEnd),
      '${words.join('·')} $plainEnd',
      '${words.join('·')} 코스',
      if (words.length > 2) '${words.take(2).join('·')} 코스',
    ];
    return tries.firstWhere((t) => t.length <= maxLength, orElse: () => '$plainEnd 코스');
  }

  /// 코스 화면의 장소들로 이름을 짓는다.
  static String ofCourse(CourseFlowData data, List<CourseStop> stops) => build(data, [
        for (final s in stops) (category: s.category, info: s.info, timeRange: s.timeRange),
      ]);

  /// 장소를 고친 코스의 이름 (2026-11-25 사용자 의견: 한옥달을 뺐는데 일정 제목은 "한옥달에서 즐기는 저녁" 그대로였다).
  /// 처음 이름(모임은 AI가 쓴 이름, 일정은 저장할 때의 이름)은 그때의 장소로 지은 것이라,
  /// 장소가 빠지거나 바뀌거나 더해지거나 순서가 바뀌면 고친 코스로 바로 다시 짓는다. 처음 코스 그대로면 [title] 그대로.
  /// [before]: [title]을 지을 때의 장소 이름(순서대로), [after]·[stops]: 고친 코스의 장소
  static String afterEdit({
    required String title,
    required List<String> before,
    required List<String> after,
    required CourseFlowData data,
    required List<TitleStop> stops,
  }) {
    final same = before.length == after.length &&
        [for (var i = 0; i < before.length; i++) before[i] == after[i]].every((e) => e);
    return same && title.trim().isNotEmpty ? title : build(data, stops);
  }

  /// 장소 하나를 제목에 쓸 느낌 말로. 전망대는 저녁(17시부터)이면 '야경'. [hour]: 그 장소에 있는 시각(시)
  /// 업종 분류("음식점 > 카페 > 커피전문점 > 스타벅스")를 자세한 칸부터 거슬러 보며 아는 말을 찾는다.
  /// 체인점은 맨 끝 칸이 가게 이름이라 건너뛰고, 끝까지 모르면 가게 이름이 들어가지 않게 칸 이름(맛집·카페·나들이·한잔)으로.
  static String feelWord(TitleStop stop, {required int hour}) {
    final path = stop.info.split(RegExp(r'[·•]')).first.split('>').map((s) => s.trim()).where((s) => s.isNotEmpty);
    for (final part in path.toList().reversed) {
      if (part.contains('전망')) return hour >= 17 ? '야경' : '전망대';
      final exact = _exactWords[part];
      if (exact != null) return exact;
      for (final (key, word) in _kindWords) {
        if (part.contains(key)) return word;
      }
    }
    return _slotWords[stop.category] ?? _slotWords['활동']!;
  }

  /// 장소를 이름에 쓰기 좋게 줄인다 (모임 이름에 쓴다).
  /// "배화여자대학교" → "배화여대", "서울대학교" → "서울대", "성수역 2호선" → "성수역"
  static String shortPlace(String name) {
    var s = name.trim();
    if (s.isEmpty) return '';
    s = s.replaceAll('여자대학교', '여대').replaceAll('대학교', '대');
    // 뒤에 붙는 호선·출구·캠퍼스 같은 설명은 뺀다.
    final first = s.split(RegExp(r'\s+')).first;
    return first;
  }

  /// 끝말: 상황(특별한 날·힐링 타임 등), 없으면 시간대.
  /// '데이트'는 연인·소개팅일 때만 (2026-11-25 사용 테스트 S13: "성수역에서 친구와 보내는 데이트").
  static String _end(CourseFlowData data, {bool weekend = true}) {
    final couple = data.withWhom.any((w) => w == '연인' || w == '소개팅');
    final note = data.situationNote.trim();
    if (data.situation == '축하할 날' && (note == '생일' || note == '기념일')) return note;
    final situationEnd = _situationEnd[data.situation];
    if (situationEnd != null) return situationEnd;
    if (couple && _dateSituations.contains(data.situation)) return '데이트';
    return _timeOfDay(data, weekend: weekend);
  }

  /// 시작 시간으로 정한 시간대. 주말이면 "주말 오후"처럼 붙인다.
  static String _timeOfDay(CourseFlowData data, {bool weekend = true}) {
    final hour = data.startTime.hour;
    final part = hour < 11
        ? '브런치'
        : hour < 14
            ? '점심'
            : hour < 17
                ? '오후'
                : hour < 21
                    ? '저녁'
                    : '밤';
    final date = data.date;
    final isWeekend = weekend && date != null && date.weekday >= DateTime.saturday;
    return isWeekend && part != '브런치' ? '주말 $part' : part;
  }

  /// "19:45 ~ 22:00" → 19. 모르면 null
  static int? _startHour(String timeRange) {
    final match = RegExp(r'^\s*(\d{1,2}):\d{2}').firstMatch(timeRange);
    return match == null ? null : int.parse(match.group(1)!);
  }

  /// 마지막 글자의 받침 번호 (0: 받침 없음, 8: ㄹ). 한글이 아니면 null
  static int? _batchim(String word) {
    final trimmed = word.trimRight();
    if (trimmed.isEmpty) return null;
    final code = trimmed.runes.last;
    if (code < 0xAC00 || code > 0xD7A3) return null;
    return (code - 0xAC00) % 28;
  }

  /// "카페와", "한정식과"
  static String _wa(String word) {
    final b = _batchim(word);
    return b == null || b == 0 ? '$word와' : '$word과';
  }

  /// "카페로", "산책으로", "방탈출로"(ㄹ받침)
  static String _ro(String word) {
    final b = _batchim(word);
    return b == null || b == 0 || b == 8 ? '$word로' : '$word으로';
  }
}
