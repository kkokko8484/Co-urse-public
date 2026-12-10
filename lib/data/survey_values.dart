import 'activity_catalog.dart';

/// 설문 선택지를 바꾸면서 예전에 저장한 값을 새 값으로 옮기는 규칙 (2026-12-03 설문 바꾸기 1단계,
/// reports/설문 바꾸기 회의 분석 2026-12-03.md 7장).
/// 내 취향(users/{uid}.preferences)·모임 응답(group_preferences)·모임(group_sessions)·저장한 코스(courses)를 읽을 때 쓴다.
/// 화면에 없는 값이 저장된 채로 남아 코스에 몰래 쓰이지 않게 한다.
/// (엔진은 예전 값도 그대로 알아듣는다. 모임 한 줄 메모·채팅에서 '많이 걷기 싫어요' 같은 말이 들어올 수 있다)
class SurveyValues {
  SurveyValues._();

  /// 예전 상황 → 새 상황. 새 목록은 '누구와'와 겹치는 말(데이트)을 빼고 어떤 날인지만 묻는다.
  static const Map<String, String> _oldSituations = {
    '기념일': '축하할 날',
    '생일': '축하할 날',
    '특별한 날': '축하할 날',
    '데이트': '평소처럼 편하게',
    '일상 데이트': '평소처럼 편하게',
    '가벼운 모임': '평소처럼 편하게',
    '여가 / 힐링': '여유롭게 쉬기',
    '활동적인 날': '신나게 놀기',
  };

  /// 상황과 직접 적은 말을 새 상황으로 옮긴다.
  /// 생일·기념일은 '축하할 날'이 되면서, 적은 말이 없으면 그 말을 적은 말로 남긴다 (코스 이름·주인공 묻기에 쓴다).
  static ({String? situation, String note}) situation(String? situation, String note) {
    final moved = _oldSituations[situation];
    if (moved == null) return (situation: situation, note: note);
    final keepWord = (situation == '생일' || situation == '기념일') && note.trim().isEmpty;
    return (situation: moved, note: keepWord ? situation! : note);
  }

  /// 하고 싶은 활동: 공연은 예매가 따로 필요해서 뺐다 ('공연·영화' → '영화').
  /// 2026-12-03 활동 세분화: 예전 칩 8개를 대분류·하위로 옮긴다 (산책 → 산책·명소, 야경 → 전망대·야경 등, [ActivityCatalog.migrate])
  static List<String> activities(Iterable<String> values) => ActivityCatalog.migrate(values);

  /// 1인 예산: '~1만원'은 뺐다 (식사·카페 두 곳이면 1만원 안으로 맞추기 어렵다) → '1~2만원'
  static String? budget(String? value) => value == '~1만원' ? '1~2만원' : value;

  /// 피하고 싶은 것: 다른 질문과 겹치는 셋을 뺐다.
  /// 사람이 많은 곳 → 웨이팅이 긴 곳(같은 기준), 걷는 거리가 먼 곳(→ 첫 화면 걷는 시간)·너무 비싼 곳(→ 예산)은 버린다.
  static List<String> avoidFactors(Iterable<String> values) => values
      .where((f) => f != '걷는 거리가 먼 곳' && f != '너무 비싼 곳')
      .map((f) => f == '사람이 많은 곳' ? '웨이팅이 긴 곳' : f)
      .toSet()
      .toList();

  /// 카페 종류 값 → 화면 이름 (2026-12-03: 커피·디저트 → 동네 카페·프랜차이즈). 값이 없으면 상관없음.
  static const Map<String, String> cafeKindNames = {'동네': '동네 카페', '프랜차이즈': '프랜차이즈'};

  /// 카페 종류: 예전 '커피'·'디저트'는 상관없음(null)으로 (디저트는 다음 단계 카페 조건으로 옮긴다)
  static String? cafeKind(String? value) => cafeKindNames.containsKey(value) ? value : null;

  /// 코스 구성 한 줄에 쓰는 카페 칸 이름 (예: '동네 카페', '프랜차이즈 카페'). 종류가 없으면 '카페'.
  static String cafeSlotLabel(String? kind) => switch (kind) {
        '동네' => '동네 카페',
        '프랜차이즈' => '프랜차이즈 카페',
        _ => '카페',
      };
}
