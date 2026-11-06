import '../models/models.dart';

/// 코스 이름 기본값. 사용자가 고른 것(만날 곳·누구와·상황·시간대)으로 한 줄을 만든다.
/// 형태: "[장소]에서 [누구와] 보내는 [상황 또는 시간대]"
/// 예: "배화여대에서 혼자 보내는 저녁", "성수동에서 연인과 보내는 기념일",
///     "강남역에서 친구와 보내는 주말 오후", "홍대에서 4명이 함께하는 생일"
/// AI가 실패해도 항상 같은 형식으로 나온다. 이름은 화면에서 눌러서 바로 고칠 수 있다.
class CourseTitle {
  CourseTitle._();

  /// 한 줄에 들어가는 길이
  static const int maxLength = 20;

  /// 누구와 → 조사를 붙인 말. 없으면 이름에 넣지 않는다.
  static const _companion = <String, String>{
    '연인': '연인과',
    '가족': '가족과',
    '친구': '친구와',
    '회사 동료': '동료와',
    '비즈니스 미팅': '거래처와',
    '혼자': '혼자',
    '부모님': '부모님과',
    '아이와 함께': '아이와',
    '반려동물과': '반려동물과',
    '단체 모임': '여럿이',
  };

  /// 상황 → 끝말. 없으면(가벼운 모임·기타) 시간대를 쓴다.
  static const _situationEnd = <String, String>{
    '기념일': '기념일',
    '생일': '생일',
    '데이트': '데이트',
    '일상 데이트': '데이트',
    '특별한 날': '특별한 날',
    '여가 / 힐링': '힐링 타임',
    '활동적인 날': '활동적인 하루',
  };

  /// 하고 싶은 활동(하나만 골랐을 때) → '보내는' 대신 쓰는 말
  static const _activityVerb = <String, String>{
    '전시': '전시 보는',
    '산책': '산책하는',
    '쇼핑': '쇼핑하는',
    '체험·공방': '체험하는',
    '게임·오락': '신나게 노는',
    '야경': '야경 보는',
    '독서': '책 읽는',
    '공연·영화': '영화 보는',
  };

  static String build(CourseFlowData data) {
    final place = data.meetingLocation;
    final names = [
      if (place != null) shortPlace(place.displayName),
      if (place != null) _district(place.address),
    ].where((n) => n.isNotEmpty).toList();

    // 소개팅은 누구와를 빼고 "○○에서의 소개팅"
    final blindDate = data.withWhom.contains('소개팅');

    final others = data.friends.where((f) => !f.isMe).length;
    final who = data.mode == FlowMode.friends && others > 0
        ? '${others + 1}명이'
        : data.withWhom.map((w) => _companion[w]).whereType<String>().firstOrNull;

    final verb = data.mode == FlowMode.friends && others > 0
        ? '함께하는'
        : data.activities.length == 1
            ? (_activityVerb[data.activities.first] ?? '보내는')
            : '보내는';

    final end = _situationEnd[data.situation] ?? _timeOfDay(data);

    String compose(String? name, {bool withVerb = true}) {
      if (blindDate) return name == null ? '설레는 소개팅' : '$name에서의 소개팅';
      // 장소도 누구와도 모르면 "저녁 코스"처럼 짧게
      if (name == null && who == null) return '$end 코스';
      final parts = [
        if (name != null) '$name에서',
        if (who != null) who,
        if (withVerb || who == null) verb,
        end,
      ];
      return parts.join(' ');
    }

    // 길면 동네 이름(구)으로 줄이고, 그래도 길면 '보내는'을 빼고, 그래도 길면 장소를 뺀다.
    final tries = [
      for (final name in names) compose(name),
      for (final name in names) compose(name, withVerb: false),
    ];
    return tries.firstWhere((t) => t.length <= maxLength, orElse: () => compose(null));
  }

  /// 장소 이름을 이름에 쓰기 좋게 줄인다.
  /// "배화여자대학교" → "배화여대", "서울대학교" → "서울대", "성수역 2호선" → "성수역"
  static String shortPlace(String name) {
    var s = name.trim();
    if (s.isEmpty) return '';
    s = s.replaceAll('여자대학교', '여대').replaceAll('대학교', '대');
    // 뒤에 붙는 호선·출구·캠퍼스 같은 설명은 뺀다.
    final first = s.split(RegExp(r'\s+')).first;
    return first;
  }

  /// "서울 종로구 필운대로1길 34" → "종로구"
  static String _district(String address) {
    for (final part in address.split(RegExp(r'\s+'))) {
      if (part.endsWith('구') || part.endsWith('군') || (part.endsWith('시') && part.length > 2)) {
        return part;
      }
    }
    return '';
  }

  /// 시작 시간으로 정한 시간대. 주말이면 "주말 오후"처럼 붙인다.
  static String _timeOfDay(CourseFlowData data) {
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
    final weekend = date != null && date.weekday >= DateTime.saturday;
    return weekend && part != '브런치' ? '주말 $part' : part;
  }
}
