import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/material.dart';

import '../data/activity_catalog.dart';
import '../data/food_catalog.dart';
import '../models/models.dart';
import '../models/transport.dart';
import '../models/weather.dart';
import 'blog_activity_service.dart';
import 'gemini_service.dart';
import 'kakao_local_service.dart';
import 'member_alias.dart';
import 'place_conditions.dart';
import 'place_info_service.dart';

/// AI가 정한 코스 기획: 칸 순서, 칸마다 카카오 검색어, 콘셉트
class AiCoursePlan {
  final List<String> slots;
  final Map<String, List<String>> queries;
  final String concept;

  const AiCoursePlan({
    required this.slots,
    required this.queries,
    required this.concept,
  });
}

/// AI에게 보여 줄 후보 한 곳 (id는 이번 요청에서만 쓰는 짧은 번호)
class AiCandidate {
  final String id;
  final KakaoPlace place;

  /// 만날 장소에서 직선거리 (m)
  final int meters;

  /// Google Places 요약 (예: "평점 4.5(120) · 보통 가격"). 없으면 빈 문자열
  final String info;

  /// 기준점에서의 도보 시간(분)과 기준점 이름 (예: "만나는 곳에서", "1번 장소에서")
  final int walkMinutes;
  final String from;

  const AiCandidate({
    required this.id,
    required this.place,
    required this.meters,
    this.info = '',
    this.walkMinutes = 0,
    this.from = '만나는 곳에서',
  });
}

/// AI가 고른 결과: 코스 제목, 한 줄 소개, 칸마다 (후보 id, 추천 이유)
class AiCoursePick {
  final String title;
  final String summary;
  final Map<String, (String, String)> picks;

  const AiCoursePick({
    required this.title,
    required this.summary,
    required this.picks,
  });
}

/// 혼자 추천에서 Gemini가 맡는 일 (docs/specs/ai_course.md 2번)
/// ① 기획: 설문 답을 조합해 칸 순서와 검색어를 정한다.
/// ③ 선택: 코드가 거른 실제 후보 중에서 칸마다 한 곳을 고르고 이유를 쓴다.
/// 실패하면 null을 돌려주고, 부르는 쪽(코드)이 지금 방식으로 대신한다.
class AiCourseService {
  /// AI가 스스로 고르는 칸 (코스 구성을 안 골랐을 때)
  static const List<String> _slots = ['식사', '카페', '활동'];

  /// 사용자가 고를 수 있는 칸 전체. 술집(2차)은 사용자가 골랐을 때만 넣는다. (CourseApiService.allSlots와 같다)
  static const List<String> _allSlots = ['식사', '카페', '활동', '술집'];

  static const String _system =
      '너는 한국에서 약속 코스를 짜 주는 도우미다. '
      '사용자는 뭘 할지 정하지 못한 사람이고, 설문 답만 준다. '
      '답들을 따로 보지 말고 조합해서 상황을 읽어라 (예: 연인 + 축하할 날 + 식사 룸 + 한식 → 기념일에 어울리는 한식 다이닝). '
      '가게 이름을 지어내지 말고, 주어진 정보와 후보 안에서만 답한다. 한국어로 답한다.';

  /// 설문 답을 AI가 읽을 문장으로 정리한다. (사용자에게는 보이지 않는다)
  String _profile(CourseFlowData data) {
    final date = data.date;
    final start = data.startTime;
    final lines = <String>[
      if (date != null) '날짜: ${date.month}월 ${date.day}일 (${const ['월', '화', '수', '목', '금', '토', '일'][date.weekday - 1]})',
      '시작: ${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}, ${data.durationHours}시간',
      if (data.meetingLocation != null) '만날 곳: ${data.meetingLocation!.displayName}',
      // 2026-12-07 날씨 (docs/specs/weather.md): 비·눈·미세먼지 등이면 야외 활동은 코드가 후보에서 뺀다
      if (data.weather case final weather?) '날씨: ${weatherLine(weather)}',
      // '기타'에 직접 적은 말이 있으면 '기타' 대신 그 말 (CourseFlowData.withWhomLabels)
      if (data.withWhomLabels.isNotEmpty) '누구와: ${data.withWhomLabels.join(', ')}',
      if (data.situationLabel case final situation?) '상황: $situation',
      if (data.cafeKind case final kind?) '카페 칸에서 원하는 종류: ${cafeKindWish(kind)}',
      // 2026-12-08: 순위와 세부 종류 (예: '1순위 한식(국물요리, 면요리) · 2순위 일식 · 마라탕'. 순위 없는 것은 직접 적은 음식)
      if (data.foodTypes.isNotEmpty) '먹고 싶은 음식: ${FoodCatalog.describe(data.foodTypes)}',
      if (data.dislikedFoods.isNotEmpty) '먹기 싫은 음식: ${data.dislikedFoods.join(', ')}',
      // 2026-12-03 설문 바꾸기 3단계: 모든 칸 공통 '분위기' 대신 칸별 자리 조건 (코스에 있는 칸만)
      if (conditionWish(data.activeConditions, data.courseSlots) case final wish?) '자리 조건: $wish',
      // 2026-12-03 활동 세분화: 대분류만 고른 것은 '놀이 중 아무거나', 하위는 그 이름 ('클라이밍')
      if (data.activities.isNotEmpty) '하고 싶은 활동: ${ActivityCatalog.describe(data.activities)}',
      if (data.priorities.isNotEmpty) '중요한 것: ${data.priorities.join(', ')}',
      if (data.budget != null) '예산: ${data.budget}',
      if (data.avoidFactors.isNotEmpty) '피하고 싶은 것: ${data.avoidFactors.join(', ')}',
      if (data.dietaryRestrictions.isNotEmpty)
        // '조금도 안 돼요(알레르기)'면 함께 알린다 (2026-12-07. 그 재료를 많이 쓰는 업종은 코드가 이미 뺐다)
        '못 먹는 음식: ${data.dietaryRestrictions.join(', ')}'
            '${data.strictDietary.isEmpty ? '' : ' (${data.strictDietary.join(', ')}은 조금도 안 됨·알레르기)'}',
      if (data.dietaryNote.trim().isNotEmpty) '음식 메모: ${data.dietaryNote.trim()}',
    ];
    return lines.join('\n');
  }

  /// AI에게 전하는 약속 시간 날씨 (2026-12-07): "비 70% · 3~6°, 미세먼지 좋음 (야외 활동은 피하고 실내 위주로)"
  static String weatherLine(CourseWeather weather) {
    final parts = [weather.headline, if (weather.airLabel case final air?) air].where((s) => s.isNotEmpty).join(', ');
    return weather.avoidOutdoor ? '$parts (야외 활동은 피하고 실내 위주로)' : parts;
  }

  /// 자리 조건을 AI에게 전하는 말 (2026-12-03 설문 바꾸기 3단계). 코스에 있는 칸의 조건만, 없으면 null.
  /// [slots]가 비었으면(AI가 칸을 정함) 식사·카페·활동 기준. 예: "식사 단체석, 카페 콘센트·카공 / 식사·카페·술집 모두: 주차"
  static String? conditionWish(List<String> conditions, List<String> slots) {
    final active = slots.isEmpty ? _slots : slots;
    final perSlot = [
      for (final v in conditions)
        if (PlaceConditions.slotOf(v) case final slot? when active.contains(slot)) '$slot ${PlaceConditions.labelOf(v)}',
    ];
    // 기본 편의(매장 안 화장실)는 전하지 않는다: 바라는 것으로 알고 장점처럼 이유마다 화장실 얘기를 썼다 (2026-12-07 사용자 의견).
    // 화장실이 매장 밖이라는 후기가 있는 곳을 피하는 건 [conditionPickRules]가 따로 말한다.
    final common = active.any(PlaceConditions.commonSlots.contains)
        ? [
            for (final label in PlaceConditions.commonOf(conditions))
              if (!PlaceConditions.basic.contains(label)) label,
          ]
        : const <String>[];
    final parts = [
      if (perSlot.isNotEmpty) perSlot.join(', '),
      if (common.isNotEmpty) '식사·카페·술집 모두: ${common.join(', ')}',
    ];
    return parts.isEmpty ? null : parts.join(' / ');
  }

  /// 기획(검색어) 규칙: 후기로 확인하는 조건은 검색어에 넣지 않고, 업종으로 맞추는 조건만 검색어에 반영한다.
  /// [kinds]: 이번 코스 칸. 끝에 줄바꿈이 붙는다 (없으면 빈 글). 술집 칸이 있으면 술집 검색어 예도 여기서 준다.
  static String conditionQueryRule(List<String> conditions, List<String> kinds) {
    String? of(String slot) => kinds.contains(slot) ? PlaceConditions.forSlot(conditions, slot) : null;
    final lines = <String>[
      if (kinds.any((k) => PlaceConditions.labelsFor(conditions, k).any(PlaceConditions.byReview)))
        '- 단체석·룸·콘센트·넓은 자리·주차·화장실 같은 자리 조건은 검색어에 넣지 마. 후보마다 코드가 블로그 후기로 확인해.',
      if (of('식사') == '왁자지껄') '- 식사 칸은 편하게 떠들 수 있는 곳으로 (예: "고깃집", "곱창", "닭갈비"). 먹고 싶은 음식이 있으면 그 음식 중에서.',
      if (of('카페') == '디저트 맛집') '- 카페 칸은 디저트가 맛있는 곳으로 (예: "디저트카페", "베이커리", "케이크").',
      if (of('카페') == '넓은 자리') '- 카페 칸은 넓은 곳이 나오는 말로 (예: "대형카페").',
      if (kinds.contains('술집'))
        switch (of('술집')) {
          '조용한 바' => '- 술집 칸(2차) 검색어는 조용히 이야기하기 좋은 곳으로 (예: "와인바", "칵테일바", "위스키바").',
          '왁자지껄' => '- 술집 칸(2차) 검색어는 왁자지껄한 곳으로 (예: "호프", "포차", "요리주점").',
          _ => '- 술집 칸(2차) 검색어 예: "와인바", "이자카야", "요리주점", "칵테일바".',
        },
    ];
    return lines.map((l) => '$l\n').join();
  }

  /// 고르기 규칙: 자리 조건 근거가 붙은 후보를 먼저, 안 된다는 후보는 다른 곳이 있으면 고르지 않는다.
  /// [slots]: 고를 칸. 끝에 줄바꿈이 붙는다 (없으면 빈 글).
  static String conditionPickRules(List<String> conditions, List<String> slots) {
    final lines = <String>[];
    String rule(String who, String label) => PlaceConditions.basic.contains(label)
        // 기본 편의(매장 안 화장실): 있다는 후기는 AI에게 보여 주지 않는다 ([PlaceConditions.withoutBasicYes]).
        // 그래서 '있다는 후기 먼저'는 말하지 않고 없다는 후기만 피하게 한다 (2026-12-07, 전에는 두 말이 엇갈렸다)
        ? '- $who "$label"은 있는 게 당연한 기본 편의라 이것 때문에 고르지 마. '
            '"${PlaceConditions.noPhrase(label)}"가 붙은 곳만 다른 후보가 있으면 고르지 마.'
        : PlaceConditions.byReview(label)
            ? '- $who 자리 조건 "$label": "${PlaceConditions.yesPhrase(label)}"가 붙은 곳을 먼저 골라. '
                '"${PlaceConditions.noPhrase(label)}"가 붙은 곳은 다른 후보가 있으면 고르지 마.'
            : '- $who 자리 조건 "$label": ${PlaceConditions.descriptions[label] ?? label}을 먼저 골라.';
    for (final slot in slots) {
      if (PlaceConditions.forSlot(conditions, slot) case final label?) lines.add(rule('$slot 칸', label));
    }
    if (slots.any(PlaceConditions.commonSlots.contains)) {
      for (final label in PlaceConditions.commonOf(conditions)) {
        lines.add(rule('식사·카페·술집', label));
      }
    }
    if (lines.isEmpty) return '';
    lines.add('- 자리 조건은 근거("…다는 후기")가 붙은 곳을 고를 때만 이유에 써 (예: "단체석 후기 있는 고깃집"). 근거 없이 된다고 쓰지 마.');
    return lines.map((l) => '$l\n').join();
  }

  /// 추천 이유에 화장실 얘기를 쓰지 않게 하는 규칙 한 줄 (고르기·이유 쓰기 둘 다, 끝에 줄바꿈 없음).
  /// 2026-12-07 규칙 다시 짜기: 화장실은 있는 게 당연한 기본 편의라 이유가 아니다. 사용자 의견: 코스 장소마다 AI 한 줄이
  /// "화장실 접근성이 좋고…", "매장 안 화장실이 편리함"이었다 ('다른 장점이 없을 때만' 쓰라고 하니 그래도 썼다).
  /// 그래도 쓰면 코드가 그 이유를 버린다 ([CourseApiService.notInReasons]).
  static const noRestroomReasonRule = '- 이유에 화장실 얘기는 쓰지 마 (있는 게 당연한 기본 편의라 장점이 아니야). 맛·분위기·활동처럼 그곳만의 장점을 써.';

  /// 카페 종류를 AI에게 전하는 말 (2026-12-03 설문 바꾸기: 커피·디저트 → 동네 카페·프랜차이즈)
  static String cafeKindWish(String kind) =>
      kind == '프랜차이즈' ? '프랜차이즈 카페 (스타벅스·투썸플레이스처럼 잘 알려진 브랜드)' : '동네 개인 카페 (프랜차이즈 말고)';

  /// 카페 칸 검색어 규칙 한 줄 (끝에 줄바꿈). 프랜차이즈 매장은 코드가 브랜드 이름으로 따로 찾는다 (CourseApiService.franchiseCafeQueries)
  static String cafeQueryRule(String kind) => kind == '프랜차이즈'
      ? '- 카페 칸은 프랜차이즈 카페로 골랐어. 카페 검색어는 "카페"처럼 짧게 둬 (브랜드 매장은 따로 찾아).\n'
      : '- 카페 칸은 동네 개인 카페로 골랐어. 카페 검색어는 개인 카페가 나오는 말로 (예: "감성카페", "로스터리카페"). 브랜드 이름은 넣지 마.\n';

  /// 제목·소개·이유 말투 규칙 (2026-11-25 사용 테스트 S13·G12)
  /// 실측: 친구끼리 코스에 "친구와의 홍대 데이트", 3명 생일 모임에 "합정 데이트", 18시 약속에 "조용한 오후".
  static String wordingRules(CourseFlowData data) {
    final couple = data.withWhom.any((w) => w == '연인' || w == '소개팅');
    final start = data.startTime.hour;
    final when = start >= 17 ? '저녁·밤' : (start >= 12 ? '오후' : '오전·점심');
    return [
      // 2026-11-25 사용자 의견: 제목에 만날 곳 이름이 있으면 그곳이 코스에 들어가는 것 같다 (앱이 짓는 이름과 같은 원칙, CourseTitle)
      '- 제목에는 가게·동네·만나는 곳 이름을 넣지 말고, 코스에 들어간 곳의 느낌(음식·활동·분위기)으로 지어.',
      if (!couple) "- 연인·소개팅이 아니니 '데이트'라는 말은 쓰지 마 (친구·가족·모임에 맞는 말로).",
      "- 시간대 말은 실제 시각에 맞게 ($when). 저녁 약속에 '오후', 낮 약속에 '밤'이라고 쓰지 마.",
      // 2026-11-25 시나리오 시험: 영화를 골랐지만 시간이 모자라 전시관을 넣었는데 소개에 "영화 관람 후"라고 썼다
      '- 실제로 넣은 장소에서 하는 일만 써. 사용자가 바랐어도 코스에 없는 활동(예: 영화 관람)을 한다고 쓰지 마.',
      // 2026-12-07 (바뀐 설문 반영 확인 S6): 이유에 "오이와 고수 없는 인도 커리"처럼 확인하지 않은 말을 썼다.
      // 코드는 그 재료가 주메뉴인 업종만 빼고, 메뉴에 그 재료가 들어가는지는 모른다.
      if (data.dietaryRestrictions.isNotEmpty || data.dietaryNote.trim().isNotEmpty)
        '- 못 먹는 음식이 그 가게 메뉴에 없다거나 빼 준다고 장담하지 마 (예: "오이·고수 없는 커리"). 메뉴 재료는 확인하지 않았어.',
      // 2026-12-05 이동 수단 (docs/specs/transport_modes.md 8절): 먼 곳은 AI가 고른 뒤 코드가 견줘서 바꾸므로
      // 제목·소개에 걷기만 하는 코스라고 쓰지 않게 한다. 걸리는 시간·요금은 화면의 탈것 줄이 따로 보여 준다.
      // (몇 분부터 타는지는 넣지 않는다: 모임은 방장 기준 GroupSession.walkLimit이라 합친 조건의 walkLimit과 다를 수 있다)
      if (data.transportMode.usesRide)
        '- 이동: 가까운 곳은 걷고, 걸어서 가기 먼 곳만 ${rideBy(data.transportMode)} 한 번 옮겨 가. '
            "걷기만 하는 코스(예: '걸어서 둘러보는')라고 쓰지 말고, 이동 시간·요금은 쓰지 마 (화면에 따로 나와).",
    ].join('\n');
  }

  /// 탈것을 말할 때 붙는 말 (2026-12-05 이동 수단): 대중교통으로 · 택시로 · 차로
  static String rideBy(TransportMode mode) => switch (mode) {
        TransportMode.walk => '걸어서',
        TransportMode.transit => '대중교통으로',
        TransportMode.taxi => '택시로',
        TransportMode.car => '차로',
      };

  /// AI에게 보여 주는 장소 줄에서 앞 장소에서 탈것으로 가는 곳 표시 (예: '대중교통으로 이동')
  static String rideMark(TransportMode mode) => '${rideBy(mode)} 이동';

  /// 고르기 규칙의 거리 줄. [ride]가 있으면 그 탈것으로 옮겨 가는 칸만 고르는 것이라(먼 곳 다시 추천, 2026-12-05)
  /// 걷는 얘기('조금 걷지만') 대신 탈것으로 간다고 알린다. 후보는 바꿀 장소에서 걸어서 [walk]분 안이다.
  static String distanceRule(int walk, {String? ride}) => ride == null
      ? '- 후보는 모두 걸어서 $walk분 안이야. 거리보다 이 사람의 취향과 검증된 정도(위쪽 후보)를 우선해.\n'
          '  ${(walk * 0.75).round()}분 넘게 걷는 곳을 고르면 이유에 "조금 걷지만 ~" 하고 짧게 밝혀.'
      : '- 이 칸은 앞 장소에서 $ride 옮겨 가는 곳이야. 후보는 모두 바꿀 장소 근처고, '
          '거리보다 이 사람의 취향과 검증된 정도(위쪽 후보)를 우선해.\n'
          '  이 칸 이유에는 걷는 얘기를 쓰지 마.';

  /// 활동 칸 기획 지침 (2026-11-25 사용 테스트 S3·사용자 의견 '활동이 동네 공원뿐', 활동 칸 다시 짜기)
  static const String activityRules = '''
- 활동은 사람들이 일부러 찾아가는 곳으로 정해. 동네 작은 공원·놀이터·체육시설은 넣지 마. 누구와 가는지에 맞게:
  연인·소개팅: 전시·공방 원데이클래스·팝업스토어·이름난 거리 산책, 저녁엔 보드게임카페·방탈출
  친구·단체·회사 동료: 방탈출·보드게임카페·볼링장·오락실·코인노래방
  부모님·가족: 이름난 거리·궁·명소 산책·박물관·전시, 저녁엔 명소 산책·백화점 (방탈출·오락실·노래방은 넣지 마)
  아이와 함께: 체험관·박물관·과학관, 저녁엔 볼링장·서점
  비즈니스 미팅: 전시나 명소 산책 (게임·노래방·볼링은 넣지 마)
  혼자: 전시·서점·공방·이름난 거리 산책, 저녁엔 서점·오락실·코인노래방·명소 산책 (보드게임카페·방탈출처럼 여럿이 하는 곳은 넣지 마)
- 이름난 거리·궁·전망대 같은 명소는 검색어 "가볼만한곳"으로 찾아. "야경"·"한강공원"은 카카오 검색 결과가 없으니 쓰지 마
  (야경은 "전망대"나 "가볼만한곳").
- 전시·미술관·박물관·공방은 보통 18시 전에 닫아. 활동이 17시 30분 이후면 그런 곳 대신 명소 산책·보드게임·방탈출·볼링·영화처럼
  그 시간에 할 수 있는 걸로 정하고 (혼자면 보드게임·방탈출 말고 위의 혼자 활동으로), 전시를 꼭 넣어야 하면 17시 전 순서에 둬.
  저녁 7시가 넘으면 공원은 넣지 마.
- 영화는 2시간쯤 걸려. 영화를 고른 사람이 아니면 활동으로 넣지 마. 공연은 예매가 따로 필요해서 넣지 마 (2026-12-03).''';

  /// ① 기획. [maxStops]는 함께 보낼 시간으로 정한 최대 장소 수.
  Future<AiCoursePlan?> plan(CourseFlowData data, {required int maxStops}) async {
    // 사용자가 코스 구성을 골랐으면 그 칸들만 (술집도 고른 경우에만), 아니면 식사·카페·활동 중에서
    final kinds = data.courseSlots.isNotEmpty
        ? [for (final s in _allSlots) if (data.courseSlots.contains(s)) s]
        : _slots;
    final schema = Schema.object(properties: {
      'slots': Schema.array(
        items: Schema.enumString(enumValues: kinds),
        description: '코스 순서. ${kinds.join('·')} 중에서 같은 칸 없이 정확히 $maxStops개',
      ),
      'queries': Schema.object(
        properties: {
          for (final slot in kinds)
            slot: Schema.array(
              items: Schema.string(),
              description: '$slot 칸의 카카오 장소 검색어 2~3개',
            ),
        },
        optionalProperties: kinds,
      ),
      'concept': Schema.string(description: '코스 콘셉트 한 줄'),
    });

    final prompt = '''
아래 사람에게 맞는 약속 코스를 기획해 줘.

${_profile(data)}

규칙:
${data.courseSlots.isNotEmpty ? '- 칸은 사용자가 고른 대로 정확히 이 순서: ${data.courseSlots.join(' → ')}. 바꾸거나 더하지 마.' : '- 칸은 식사, 카페, 활동 중에서 고르고 같은 칸은 한 번만. 꼭 $maxStops곳을 채워.'}
- 점심(11~14시)이나 저녁(17:30~20:30) 시간이 걸치면 식사를 넣고, 그 시간대에 오게 순서를 정해.
- 검색어는 카카오맵에서 가게를 찾을 짧은 말 (2~10자). 동네 이름이나 가게 이름은 넣지 마.
  예: "한정식", "루프탑 카페", "방탈출", "보드게임카페"
- 피하고 싶은 것, 못 먹는 음식, 먹기 싫은 음식은 검색어에 넣지 마.
- 먹고 싶은 음식이 여러 개면 식사 검색어에 순위대로 하나씩 빠짐없이 넣어 (예: 1순위 한식, 2순위 일식 → "한식", "돈카츠"). 3개가 넘으면 앞의 3개만.
- 괄호 안은 그 음식에서 고른 종류야. 검색어도 그 종류로 (예: 한식(국물요리) → "국밥"·"찌개". 같은 한식이라도 생선구이·고깃집은 아니야).
- 하고 싶은 활동이 있으면 활동 검색어는 그 활동으로 (예: 전시 → "미술관", 놀이 중 아무거나 → "보드게임카페", 클라이밍 → "클라이밍").
$activityRules
- 식사 칸은 음식점만이야. 술집·이자카야·와인바 같은 곳은 술집 칸에만 넣어.
${wordingRules(data)}
${conditionQueryRule(data.activeConditions, kinds)}${data.cafeKind == null || !kinds.contains('카페') ? '' : cafeQueryRule(data.cafeKind!)}- 키즈카페는 아이와 함께일 때 카페 칸에만 넣을 수 있어. 활동 칸에는 넣지 마.
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: _system,
      );

      final slots = <String>[];
      for (final slot in (json['slots'] as List<dynamic>? ?? [])) {
        final name = slot.toString();
        if (kinds.contains(name) && !slots.contains(name)) slots.add(name);
      }
      if (slots.isEmpty) return null;
      // AI가 칸을 덜 채우면 빠진 칸을 뒤에 붙인다. (처음 제안은 항상 [maxStops]곳, 식사 위치는 코드가 다시 맞춘다)
      for (final slot in kinds) {
        if (slots.length >= maxStops) break;
        if (!slots.contains(slot)) slots.add(slot);
      }
      // 사용자가 고른 코스 구성이 있으면 AI 답과 상관없이 그 순서 (검색어도 그 칸들로 받는다)
      if (data.courseSlots.isNotEmpty) {
        slots
          ..clear()
          ..addAll(data.courseSlots);
      }

      final rawQueries = json['queries'] as Map<String, dynamic>? ?? {};
      final queries = <String, List<String>>{
        for (final slot in slots)
          slot: [
            for (final q in (rawQueries[slot] as List<dynamic>? ?? []))
              if (q.toString().trim().isNotEmpty && q.toString().trim().length <= 20)
                q.toString().trim(),
          ].take(3).toList(),
      };

      return AiCoursePlan(
        slots: slots.take(maxStops).toList(),
        queries: queries,
        concept: json['concept']?.toString() ?? '',
      );
    } catch (e) {
      debugPrint('AI 코스 기획 실패, 기본 방식으로 진행: $e');
      return null;
    }
  }

  /// 직접 찾기에 쓴 문장("조용하고 창가 자리 있는 카페")을 그 칸의 카카오 검색어 1~3개로 바꾼다.
  /// 실패하면 null (문장을 그대로 검색한다).
  Future<List<String>?> queriesFromSentence(String slot, String sentence) async {
    final schema = Schema.object(properties: {
      'queries': Schema.array(
        items: Schema.string(),
        description: '카카오맵 장소 검색어 1~3개',
      ),
    });

    final prompt = '''
사용자가 코스의 "$slot" 칸에 넣을 곳을 이렇게 찾고 있어: "$sentence"
카카오맵에서 가게를 찾을 짧은 검색어(2~10자) 1~3개로 바꿔 줘.
- 반드시 "$slot"에 맞는 가게 종류로만 (식사 = 음식점·술집, 카페 = 카페·디저트, 활동 = 놀거리·전시·공원 등)
- 동네 이름이나 가게 이름은 사용자가 직접 쓴 경우에만 넣어.
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: _system,
        timeout: const Duration(seconds: 6),
      );
      final queries = [
        for (final q in (json['queries'] as List<dynamic>? ?? []))
          if (q.toString().trim().isNotEmpty && q.toString().trim().length <= 20)
            q.toString().trim(),
      ].take(3).toList();
      return queries.isEmpty ? null : queries;
    } catch (e) {
      debugPrint('AI 문장 검색어 변환 실패, 문장 그대로 검색: $e');
      return null;
    }
  }

  /// ③ 선택. [candidates]는 칸마다 코드가 거른 후보.
  /// [fixed]: 이미 정한 장소들 (예: "1. 식사 스시 하루 / 2. 카페 블루보틀"). 다음 칸을 고를 때 넘긴다.
  Future<AiCoursePick?> pick(
    CourseFlowData data,
    AiCoursePlan plan,
    Map<String, List<AiCandidate>> candidates, {
    String? fixed,
    String? note,
    Set<String> rideSlots = const {},
  }) async {
    // 후보가 있는 칸만 고르게 한다. (2026-11-25 속도: 전에는 칸을 제한하지 않아서 1번만 물어도
    // 활동·카페까지 지어낸 id로 답해, 버리는 답을 쓰느라 시간이 더 걸렸다)
    final asked = [
      for (final e in candidates.entries)
        if (e.value.isNotEmpty) e.key,
    ];
    if (asked.isEmpty) return null;
    // 후보 id만 고를 수 있게 묶는다 (2026-11-25 사용 테스트 G1: AI가 "극동갤러리"처럼 가게 이름으로 답해서 선택이 버려졌다)
    final ids = [
      for (final slot in asked)
        for (final c in candidates[slot] ?? const <AiCandidate>[]) c.id,
    ];
    final schema = Schema.object(properties: {
      'title': Schema.string(description: '코스 제목, 20자 이내'),
      'summary': Schema.string(description: '코스 한 줄 소개, 40자 이내'),
      'picks': Schema.array(
        items: Schema.object(properties: {
          'slot': Schema.enumString(enumValues: asked),
          'id': Schema.enumString(enumValues: ids, description: '후보 목록 앞의 id (p1처럼). 가게 이름을 쓰지 마'),
          'reason': Schema.string(description: '이 사람에게 이곳을 추천하는 이유를 짧은 한 구절로, 20자 안팎'),
        }),
      ),
    });

    final buffer = StringBuffer();
    for (final slot in candidates.keys) {
      final list = candidates[slot] ?? const [];
      if (list.isEmpty) continue;
      buffer.writeln('[$slot]');
      for (final c in list) {
        // 기본 편의(매장 안 화장실)가 '있다'는 후기는 AI에게 보여 주지 않는다 (2026-12-07 규칙 다시 짜기:
        // 그 말을 보고 화장실 있는 곳을 고르고 이유도 화장실로 썼다). 없다는 후기는 그대로 보여 준다.
        final info = PlaceConditions.withoutBasicYes(c.info);
        buffer.writeln(
          '${c.id}: ${c.place.name} / ${c.place.categoryName}'
          ' / ${c.from} 도보 약 ${c.walkMinutes}분'
          '${info.isEmpty ? '' : ' / $info'}',
        );
      }
    }

    // 장소 사이 걷는 시간 기준 (혼자는 첫 단계에서 고른 값, 모임은 방장이 정한 값)
    final walk = data.walkLimit;
    // 탈것으로 옮겨 가는 칸만 고를 때(먼 곳 다시 추천)는 걷는 거리 규칙 대신 탈것 규칙 ([rideSlots], 2026-12-05)
    final rideOnly = rideSlots.isNotEmpty && asked.every(rideSlots.contains);
    final prompt = '''
아래 사람에게 맞게 칸마다 후보 중 한 곳을 골라 줘.

${_profile(data)}
코스 콘셉트: ${plan.concept}
코스 순서: ${plan.slots.join(' → ')}
${fixed == null ? '' : '이미 정한 장소: $fixed\n'}${note == null ? '' : '$note\n'}
후보 (칸마다 위쪽일수록 이 사람이 고른 음식·활동에 맞고, 평점·리뷰 수·최근 블로그 글이 좋은 곳):
$buffer
후보는 이미 이 기준으로 걸렀어: 폐업·휴업, 그 시간에 영업 안 함, 리뷰 ${PlaceInfoService.minReviewsToJudge}개 이상인데 평점 ${PlaceInfoService.lowRating} 미만,
가격 정보가 있는 곳 중 1인 가격이 예산을 넘는 곳(가격 정보가 없는 곳은 남겼어), 피하고 싶은 것·못 먹는 음식에 걸리는 업종.
카카오맵 평점이 없는 가게는 최근 ${BlogActivityService.recentMonths}개월 안에 블로그 글이 있는 곳만 남겼어.
복합쇼핑몰은 카카오맵 리뷰 ${PlaceInfoService.verifiedMallReviews}개 이상인, 많이 찾는 곳만 남겼어. 백화점·복합쇼핑몰은 좋은 활동 장소야.
"웨이팅 후기 많음"은 최근 블로그 글 미리보기에 웨이팅·줄 서기 얘기가 여러 번 나온 곳이야.
'단체석 있다는 후기 "…"'처럼 자리 조건 근거가 붙은 곳은 제목에 그 가게 이름이 있는 블로그 후기에서 찾은 거야 (따옴표 안은 후기 일부).

규칙:
- 고를 칸: ${asked.join(', ')}. 이 칸마다 한 곳씩, 반드시 후보 목록 앞의 id(p1처럼)만 골라. 가게 이름을 id로 쓰지 마. 이미 정한 장소는 picks에 넣지 마.
- 다른 칸의 후보 id를 고르지 마 (활동 칸은 [활동] 후보 중에서).
- 활동은 일부러 찾아갈 만한 곳(전시·팝업·공방·방탈출·보드게임·전망대·이름난 큰 공원 등)을 먼저 골라. 동네 작은 공원은 다른 후보가 없을 때만.
${wordingRules(data)}
- 먹고 싶은 음식이 있으면 식사는 그 음식 가게로, 하고 싶은 활동이 있으면 활동은 그 활동을 하는 곳으로 골라 (후보에 있으면).
- 음식에 순위가 있으면 1순위 음식 가게를 먼저, 없을 때만 2순위·3순위로. 괄호 안 종류를 골랐으면 그 종류 가게로 (한식(국물요리) → 국밥·찌개집, 생선구이집 아님).
- 반려동물과 함께면 "애견동반으로 나온 곳"을 먼저 골라.
${conditionPickRules(data.activeConditions, asked)}- 피하고 싶은 것에 웨이팅이 긴 곳이 있으면 "웨이팅 후기 많음"인 곳은 고르지 마.
  사람이 많은 곳을 피하는 사람이면 식사·카페·술집에서만 그렇게 해. 활동(전시·팝업·쇼핑몰 등)은 사람이 많은 게 당연하니 그 이유로 피하지 마.
- 못 먹는 음식이 주재료인 가게는 고르지 마 (예: 견과류 → 견과류를 많이 쓰는 디저트 가게).
${distanceRule(walk, ride: rideOnly ? rideBy(data.transportMode) : null)}
- 평점이 있으면 참고하되, 평점이 없거나 "리뷰 n개뿐"인 가게도 취향에 맞으면 골라도 돼. 리뷰가 적은 가게를 평점으로 칭찬하지 마.
- 추천 이유는 이 사람의 설문 답과 연결해서 20자 안팎의 짧은 한 구절로 써 (예: "혼자 가볍게 들르기 좋은 곳", "대화 나누기 편한 분위기").
  "~할 수 있어요"처럼 문장을 길게 늘이지 마. 후보에 없는 사실(메뉴, 가격, 평점)은 지어내지 마.
$noRestroomReasonRule
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: _system,
      );

      final picks = <String, (String, String)>{};
      for (final item in (json['picks'] as List<dynamic>? ?? [])) {
        if (item is! Map<String, dynamic>) continue;
        final slot = item['slot']?.toString() ?? '';
        if (!_allSlots.contains(slot) || picks.containsKey(slot)) continue;
        picks[slot] = (
          item['id']?.toString() ?? '',
          item['reason']?.toString().trim() ?? '',
        );
      }

      return AiCoursePick(
        title: json['title']?.toString().trim() ?? '',
        summary: json['summary']?.toString().trim() ?? '',
        picks: picks,
      );
    } catch (e) {
      debugPrint('AI 코스 선택 실패, 기본 방식으로 진행: $e');
      return null;
    }
  }
}

/// 채팅 수정에서 AI가 정한 편집 동작 하나 (docs/specs/ai_course.md 채팅 수정)
/// AI는 장소를 고르지 않는다. 어느 칸을 어떻게 바꿀지와 검색어만 정하고, 장소는 기존 편집 코드가 고른다.
class ChatEditAction {
  /// replace(다른 곳으로) / remove(빼기) / add(넣기) / first(맨 앞으로) / last(맨 뒤로)
  final String type;
  final String slot;

  /// 사용자가 바라는 것 한 마디 (예: "조용한", "더 가까운"). 없으면 빈 문자열
  final String wish;

  /// 바꾸거나 넣을 때 쓸 카카오 검색어 (예: "조용한 카페"). 없으면 처음 추천의 검색어
  final List<String> queries;

  const ChatEditAction({required this.type, required this.slot, this.wish = '', this.queries = const []});
}

/// 채팅 수정 결과: 답 한 줄 + 편집 동작들. 동작이 비면 이해하지 못한 것.
class ChatEditPlan {
  final String reply;
  final List<ChatEditAction> actions;

  const ChatEditPlan({required this.reply, required this.actions});
}

/// 자주 쓰는 동네 이름 (채팅 수정 검색어에서 지운다. 만날 곳 이름은 따로 본다)
const List<String> _areaNames = [
  '홍대', '합정', '상수', '망원', '연남', '성수', '서울숲', '뚝섬', '건대', '이태원', '한남', '해방촌', '신사', '가로수길',
  '압구정', '청담', '강남', '역삼', '신촌', '이대', '종로', '익선', '을지로', '명동', '잠실', '송리단길', '여의도',
  '서촌', '북촌', '삼청', '혜화', '대학로', '왕십리', '문래', '용산', '삼각지', '광화문', '시청', '판교', '노원', '신림',
  // 서울 밖 (2026-12-09 전국, lib/data/korea_areas.dart의 주요 동네)
  // 서울에도 있는 이름(성산·보문·정자·궁동 등)은 서울 코스 수정 검색어가 바뀌지 않게 넣지 않는다
  '서면', '전포', '해운대', '광안리', '센텀', '동성로', '수성못', '은행동', '둔산', '충장로', '양림', '송도',
  '부평', '청라', '행궁', '인계', '광교', '서현', '범계', '일산', '동탄', '황리단길', '객리단길', '애월', '함덕',
];

/// 검색어에서 동네·역 이름 낱말을 지운다 (예: "홍대 조용한 전시" → "조용한 전시", "합정역 갤러리" → "갤러리").
/// 낱말이 다 지워지면 원래 말을 돌려준다 (가게 이름 한 낱말일 수 있다). (2026-11-25 사용 테스트 G6)
String stripAreaNames(String query, CourseFlowData data) {
  final words = query.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.length < 2) return query.trim();
  final meeting = data.meetingLocation?.displayName ?? '';
  final meetingWords = {
    for (final w in meeting.split(RegExp(r'\s+')))
      if (w.length >= 2) ...[w, w.replaceAll(RegExp(r'(역|동)$'), '')],
  }..removeWhere((w) => w.length < 2);
  bool isArea(String w) {
    final bare = w.replaceAll(RegExp(r'(역|동|구|입구|근처|쪽)$'), '');
    return _areaNames.contains(w) ||
        _areaNames.contains(bare) ||
        meetingWords.contains(w) ||
        meetingWords.contains(bare) ||
        (RegExp(r'^[가-힣]{1,4}(역|동|구)$').hasMatch(w) && !const ['활동', '이동', '운동'].contains(w));
  }

  final kept = words.where((w) => !isArea(w)).toList();
  return kept.isEmpty ? query.trim() : kept.join(' ');
}

extension AiChatEdit on AiCourseService {
  /// 문장 요청("카페는 조용한 데로, 활동은 빼 줘")을 편집 동작으로 바꾼다. 실패하면 null.
  /// [course]: 지금 코스 (예: "1. 식사 덕자네방앗간 / 2. 카페 베이커스트 브라운")
  Future<ChatEditPlan?> chatEdit(CourseFlowData data, String course, String request) async {
    const slots = AiCourseService._allSlots;
    final schema = Schema.object(properties: {
      'reply': Schema.string(description: '사용자에게 할 짧은 답 한 줄 (무엇을 찾아볼지), 40자 이내. 결과를 단정하지 마'),
      'actions': Schema.array(
        items: Schema.object(
          properties: {
            'type': Schema.enumString(
              enumValues: ['replace', 'remove', 'add', 'first', 'last'],
              description: 'replace 다른 곳으로 바꾸기, remove 빼기, add 넣기, first 맨 앞으로, last 맨 뒤로',
            ),
            'slot': Schema.enumString(enumValues: slots),
            'wish': Schema.string(description: '바라는 것 한 마디 (예: 조용한, 더 가까운, 저렴한). 없으면 빈 문자열'),
            'queries': Schema.array(
              items: Schema.string(),
              description: 'replace·add일 때 그 칸의 카카오 장소 검색어 1~3개 (2~10자). 바라는 게 없으면 빈 목록',
            ),
          },
          optionalProperties: ['wish', 'queries'],
        ),
      ),
    });

    final prompt = '''
약속 코스를 사용자의 말대로 고치려고 해. 말을 편집 동작으로 바꿔 줘.

${_profile(data)}
지금 코스: $course
사용자의 말: "$request"

규칙:
- 칸은 식사, 카페, 활동, 술집(2차)이고 칸마다 한 곳, 코스는 최대 3곳. 지금 코스에 없는 칸을 원하면 add, 있는 칸을 다른 곳으로 원하면 replace.
- 이미 3곳인데 새 칸을 원하면, 사용자가 뺄 곳을 말했을 때만 remove와 add를 함께 해. 말하지 않았으면 add만 해. (앱이 한 곳을 빼라고 알려 준다)
- 이자카야·와인바처럼 술 마시는 곳은 술집 칸이야. 식사 칸에 넣지 마.
- "밥을 마지막에"처럼 순서는 first/last로. 말하지 않은 칸은 건드리지 마.
- 검색어는 카카오맵에서 가게를 찾을 장소 종류만 (예: "전시", "갤러리", "조용한 카페", "보드게임카페").
  "홍대", "합정", "성수" 같은 동네·역 이름은 절대 넣지 마 (앱이 이미 근처에서 찾는다). 사용자가 가게 이름을 말했으면 그 이름을 검색어로.
- reply는 무엇을 찾아볼지 말해 (예: "조용한 전시를 찾아볼게요"). 찾은 결과는 앱이 따로 알려 주니 "바꿨어요"처럼 단정하지 마.
- 코스와 상관없는 말이거나 이해할 수 없으면 actions는 빈 목록, reply에 어떻게 말하면 되는지 짧게.
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: AiCourseService._system,
        timeout: const Duration(seconds: 12),
      );
      final actions = <ChatEditAction>[];
      for (final item in (json['actions'] as List<dynamic>? ?? [])) {
        if (item is! Map<String, dynamic>) continue;
        final slot = item['slot']?.toString() ?? '';
        final type = item['type']?.toString() ?? '';
        if (!slots.contains(slot) || !['replace', 'remove', 'add', 'first', 'last'].contains(type)) continue;
        actions.add(ChatEditAction(
          type: type,
          slot: slot,
          wish: item['wish']?.toString().trim() ?? '',
          // 동네·역 이름은 지운다 (G6: "홍대 조용한 전시"처럼 넣으면 근처 검색이 0건이 됐다)
          queries: <String>{
            for (final q in (item['queries'] as List<dynamic>? ?? []))
              if (stripAreaNames(q.toString(), data) case final cleaned when cleaned.isNotEmpty && cleaned.length <= 20)
                cleaned,
          }.take(3).toList(),
        ));
      }
      return ChatEditPlan(reply: json['reply']?.toString().trim() ?? '', actions: actions);
    } catch (e) {
      debugPrint('AI 채팅 수정 실패: $e');
      return null;
    }
  }
}

/// 모임 'AI에게 수정 요청하기'의 말 → 칩 값 (2026-12-08 B안). 전에는 말을 카카오 검색어로 바꿨는데
/// 엉뚱한 검색어가 섞여 바란 것과 다른 곳이 후보가 됐다. 이제 AI는 앱의 표(음식·활동·자리 조건) 값 중에서만 고른다.
extension AiRequestPick on AiCourseService {
  /// 수정 요청 한 마디를 표의 값([table]: 칸 → 갈래 → 세부)으로 바꾼다. 표에 없는 값·코스에 없는 칸은 버린다. 실패하면 null.
  /// 결과: (칸, 값) 목록 (칸마다 하나), 칸을 빼거나 더하거나 순서를 바꾸려는 말인지
  Future<({List<(String, String)> picks, bool structure})?> requestPicks(
    CourseFlowData data,
    String course,
    Map<String, Map<String, List<String>>> table,
    String request,
  ) async {
    final valuesBySlot = {
      for (final e in table.entries) e.key: {for (final g in e.value.entries) ...[g.key, ...g.value]},
    };
    final allValues = {for (final v in valuesBySlot.values) ...v}.toList();
    if (allValues.isEmpty) return null;
    final schema = Schema.object(properties: {
      'picks': Schema.array(
        items: Schema.object(properties: {
          'slot': Schema.enumString(enumValues: table.keys.toList()),
          'value': Schema.enumString(enumValues: allValues),
        }),
      ),
      'structure': Schema.boolean(description: '칸을 빼거나 더하거나 순서를 바꾸려는 말이면 true'),
    });
    final lines = [
      for (final e in table.entries)
        '- ${e.key}: ${[for (final g in e.value.entries) g.value.isEmpty ? g.key : '${g.key}(${g.value.join(', ')})'].join(' / ')}',
    ].join('\n');

    final prompt = '''
모임 약속 코스를 고치고 싶다는 말을 아래 표의 값으로 바꿔 줘. 앱은 표의 값으로만 장소를 찾는다.

지금 코스: $course
사용자의 말: "$request"

칸마다 고를 수 있는 값 (갈래(세부, ...) 꼴):
$lines

규칙:
- 말에 가장 가까운 값을 골라. 세부를 말했으면 세부, 갈래만 말했으면 갈래. 표에 맞는 값이 없으면 그 칸은 넣지 마. 값을 지어내지 마.
- 사용자가 바꾸자고 말한 것만 넣어. 말에 나오지 않은 칸은 picks에 넣지 마 (예: "점심은 돈가스로 바꾸고 싶어" → 식사 돈가스 하나만, 카페·활동은 넣지 않는다).
- 칸 이름 없이 값만 말했으면 그 값으로 칸을 정해 (예: "파스타 먹고 싶어" → 식사 파스타, "쇼핑하고 싶어" → 활동 구경·쇼핑).
- "고기 말고 파스타"처럼 싫은 것과 바라는 것이 함께 있으면 바라는 것만.
- 한 칸에 하나만, 지금 코스에 있는 칸만. 칸을 빼거나 더하거나 순서를 바꾸려는 말이면 picks는 비우고 structure를 true로.
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: AiCourseService._system,
        timeout: const Duration(seconds: 12),
      );
      final picks = <(String, String)>[];
      for (final item in (json['picks'] as List<dynamic>? ?? [])) {
        if (item is! Map) continue;
        final value = item['value']?.toString() ?? '';
        var slot = item['slot']?.toString() ?? '';
        // 값이 다른 칸의 것이면 그 칸으로 (예: 활동 칸에 '파스타')
        if (!(valuesBySlot[slot]?.contains(value) ?? false)) {
          slot = valuesBySlot.entries.where((e) => e.value.contains(value)).firstOrNull?.key ?? '';
        }
        if (slot.isEmpty || picks.any((p) => p.$1 == slot)) continue;
        picks.add((slot, value));
      }
      return (picks: picks, structure: json['structure'] == true);
    } catch (e) {
      debugPrint('AI 수정 요청 칩 고르기 실패: $e');
      return null;
    }
  }
}

/// 이미 정해진 장소들에 추천 이유만 쓰게 한다.
/// (다시 추천·교체·AI 실패로 코드가 고른 장소는 AI 이유가 없어서, 코스 화면에서 그 장소만 이유가 비던 문제)
extension AiCourseReasons on AiCourseService {
  /// [places]마다 이유 한 줄. 실패하면 null. 결과 길이는 [places]와 같다 (못 쓴 곳은 빈 문자열).
  /// [byRide]: 앞 장소에서 탈것으로 옮겨 가는 곳의 번호([places] 안 순서). 그 줄에 '대중교통으로 이동'처럼 붙인다 (2026-12-05).
  /// [notAbout]: 번호 → 바란 활동이 근처에 없어 대신 고른 활동 칸에서 이유에 쓰면 안 되는 낱말 (2026-12-07 S6)
  Future<List<String>?> explain(
    CourseFlowData data,
    List<({String name, String category, String info})> places, {
    Set<int> byRide = const {},
    Map<int, List<String>> notAbout = const {},
  }) async {
    if (places.isEmpty) return const [];
    final schema = Schema.object(properties: {
      'reasons': Schema.array(
        items: Schema.object(properties: {
          'index': Schema.integer(description: '장소 번호'),
          'reason': Schema.string(description: '이 사람에게 이곳을 추천하는 이유를 짧은 한 구절로, 20자 안팎'),
        }),
      ),
    });

    final list = StringBuffer();
    for (var i = 0; i < places.length; i++) {
      final p = places[i];
      final avoid = notAbout[i] ?? const <String>[];
      list.writeln('${i + 1}: ${p.name} / ${p.category}${p.info.isEmpty ? '' : ' / ${p.info}'}'
          '${byRide.contains(i) ? ' / 앞 장소에서 ${AiCourseService.rideMark(data.transportMode)}' : ''}'
          // 바란 활동(예: 미디어아트)이 근처에 없어 대신 고른 곳: 그 활동을 하는 곳처럼 쓰지 않게
          '${avoid.isEmpty ? '' : ' / 바란 활동이 아니라 대신 고른 곳 (이유에 ${avoid.join('·')} 이야기를 쓰지 마)'}');
    }

    final prompt = '''
아래 사람의 코스에 들어간 장소마다 추천 이유를 한 줄씩 써 줘.

${_profile(data)}
장소:
$list
규칙:
- 이유는 이 사람의 설문 답(누구와, 상황, 자리 조건, 취향)과 연결해서 20자 안팎의 짧은 한 구절로
  (예: "혼자 가볍게 들르기 좋은 곳", "대화 나누기 편한 분위기"). 문장을 길게 늘이지 마.
- 자리 조건(단체석·주차 등)은 장소 정보에 "…다는 후기" 근거가 있을 때만 이유에 써.
${AiCourseService.noRestroomReasonRule}
- 장소 정보에 없는 사실(메뉴, 가격, 평점)은 지어내지 마. 리뷰가 적은 곳을 평점으로 칭찬하지 마.
${AiCourseService.wordingRules(data)}
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: AiCourseService._system,
      );
      final reasons = List.filled(places.length, '');
      for (final item in (json['reasons'] as List<dynamic>? ?? [])) {
        if (item is! Map<String, dynamic>) continue;
        final index = ((item['index'] as num?)?.toInt() ?? 0) - 1;
        if (index < 0 || index >= places.length) continue;
        reasons[index] = item['reason']?.toString().trim() ?? '';
      }
      return reasons;
    } catch (e) {
      debugPrint('AI 추천 이유 쓰기 실패: $e');
      return null;
    }
  }
}

/// 모임 메모에서 읽어 낸 조건 (앱 설문 선택지 안의 값만)
class MemoHints {
  final List<String> avoidFactors;
  final List<String> dietaryRestrictions;
  final List<String> likeFoods;
  final List<String> dislikeFoods;

  const MemoHints({
    this.avoidFactors = const [],
    this.dietaryRestrictions = const [],
    this.likeFoods = const [],
    this.dislikeFoods = const [],
  });
}

/// 모임 후보 하나에 대한 AI 설명
class GroupCandidateText {
  final String title;
  final String summary;

  /// userId → 이 사람에게 이 코스가 맞는(또는 아쉬운) 이유
  final Map<String, String> reasons;

  /// 장소 이름 → 카드에 보일 한 줄 장소 소개 (2026-12-10, 예: '히레카츠가 인기인 돈가스·우동집')
  final Map<String, String> placeLines;

  const GroupCandidateText({
    required this.title,
    required this.summary,
    required this.reasons,
    this.placeLines = const {},
  });
}

/// 모임 후보 한 코스의 AI 기획: 기준(A/B/C), 기준에 맞춘 콘셉트, 칸마다 검색어
class GroupCoursePlan {
  final String id;
  final String concept;
  final Map<String, List<String>> queries;

  const GroupCoursePlan({required this.id, required this.concept, required this.queries});
}

/// AI ① 결과: 모임 정리 한 단락 + 기준이 다른 세 코스 기획
class GroupPlan {
  final String summary;
  final List<GroupCoursePlan> courses;

  const GroupPlan({required this.summary, required this.courses});
}

/// 모임에서 Gemini가 맡는 일 (docs/specs/group_recommend.md 4번)
/// ① 모두의 설문·메모·주인공을 읽고 모임을 정리하고, 기준이 다른 세 코스를 기획한다.
/// ② 코스마다 코드가 거른 실제 후보 중에서 장소를 고른다 (AiCourseService.pick).
/// ③ 후보 제목·소개·멤버별 이유를 쓴다. 메모 해석도 맡는다.
class GroupAiService {
  static const String _system =
      '너는 친구 모임의 약속 코스를 정리해 주는 도우미다. '
      '주어진 정보 안에서만 답하고, 없는 사실은 지어내지 않는다. 한국어로 답한다.';

  /// 메모에서 AI가 읽은 음식 한 개를 다듬는다. 따옴표·앞뒤 공백을 빼고, 띄어쓰기 없는 10자 이하 말만 (아니면 null).
  /// 예: " 고기 " → 고기, "\"마라탕\"" → 마라탕, "매운 거 빼고 다" → null
  static String? memoFood(String raw) {
    final food = raw.trim().replaceAll(RegExp('["\'“”‘’]'), '');
    if (food.isEmpty || food.length > 10 || food.contains(RegExp(r'\s'))) return null;
    return food;
  }

  /// 메모가 '먹을 수 없다'는 말인지 (알레르기·못 먹음·체질 등). 아니면 싫은 정도로 본다. (2026-11-25 사용 테스트 G13)
  /// 저장된 '그 밖에 못 먹는 음식'(예: "새우, 땅콩")은 메모 앞에 붙어 오는데, 그건 처음부터 못 먹는 것이라 [GroupRecommendService.memoText]가
  /// "못 먹는 음식:"을 붙여 준다.
  static bool memoSaysCannotEat(String memo) => RegExp(
        r'알레르기|알러지|못\s*먹|먹으면\s*안|안\s*맞|탈\s*나|두드러기|체질|비건|채식|할랄|글루텐|유당',
      ).hasMatch(memo);

  /// 메모 해석. [notes]: userId → 메모(한 줄 메모 + 그 밖에 못 먹는 음식). [options]: 앱 설문 선택지.
  /// 피할 것·못 먹는 것은 선택지 값으로만, 먹고 싶은/싫은 음식은 칩에 없는 말도 돌려준다 ([memoFood]). 실패하면 빈 결과.
  Future<Map<String, MemoHints>> readMemos(
    Map<String, String> notes, {
    required List<String> avoidOptions,
    required List<String> dietaryOptions,
    required List<String> foodOptions,
  }) async {
    final entries = notes.entries.where((e) => e.value.trim().isNotEmpty).toList();
    if (entries.isEmpty) return const {};

    final ids = [for (var i = 0; i < entries.length; i++) 'm${i + 1}'];
    Schema list(List<String> values) =>
        Schema.array(items: Schema.enumString(enumValues: values));
    // 음식은 칩에 없는 말("고기 먹고 싶어요" → 고기)도 받아야 해서 글자로 받고 코드가 다듬는다 ([memoFood])
    Schema foods(String description) => Schema.array(items: Schema.string(), description: description);

    final schema = Schema.object(properties: {
      'members': Schema.array(
        items: Schema.object(properties: {
          'id': Schema.enumString(enumValues: ids),
          'avoid': list(avoidOptions),
          'dietary': list(dietaryOptions),
          'likeFoods': foods('먹고 싶은 음식'),
          'dislikeFoods': foods('먹기 싫은 음식'),
        }),
      ),
    });

    final prompt = '''
모임 참여자들이 설문에 남긴 메모야. 메모에서 코스에 반영할 조건만 골라 줘.
메모에 없는 조건은 넣지 마. 해당 없으면 빈 목록.

${[for (var i = 0; i < entries.length; i++) '${ids[i]}: "${entries[i].value.trim()}"'].join('\n')}

- avoid: 피하고 싶은 것 (예: "많이 걷기 싫어요" → 걷는 거리가 먼 곳)
- dietary: 못 먹는 음식·알레르기. "알레르기", "못 먹어요", "먹으면 안 돼요"처럼 먹을 수 없다고 한 경우만
  (예: "새우 알레르기" → 갑각류, "땅콩 못 먹어요" → 견과류). "별로예요", "싫어요"는 dietary에 넣지 마.
- likeFoods / dislikeFoods: 먹고 싶은 / 먹기 싫은 음식. ${foodOptions.join('·')} 중 맞는 게 있으면 그 이름으로,
  없으면 짧은 음식 이름 하나로 (예: "고기 먹고 싶어요" → 고기, "오늘은 면 말고" → 면, "중국집은 별로" → 중식, "회는 별로예요" → 회).
  못 먹는 것(알레르기)은 dietary에, 그냥 싫은 것만 dislikeFoods에.
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: _system,
      );

      List<String> pickFrom(dynamic raw, List<String> allowed) => [
            for (final v in (raw as List<dynamic>? ?? []))
              if (allowed.contains(v.toString())) v.toString(),
          ];
      List<String> foodsFrom(dynamic raw) => {
            for (final v in (raw as List<dynamic>? ?? []))
              if (memoFood(v.toString()) case final food?) food,
          }.toList();

      final result = <String, MemoHints>{};
      for (final item in (json['members'] as List<dynamic>? ?? [])) {
        if (item is! Map<String, dynamic>) continue;
        final index = ids.indexOf(item['id']?.toString() ?? '');
        if (index < 0) continue;
        result[entries[index].key] = MemoHints(
          avoidFactors: pickFrom(item['avoid'], avoidOptions),
          // 먹을 수 없다는 말이 없으면 '못 먹는 것'으로 막지 않는다 (2026-11-25 사용 테스트 G13:
          // "회는 별로예요"를 회·날것 금지로도 읽어서, 싫은 정도가 알레르기처럼 다뤄졌다)
          dietaryRestrictions:
              memoSaysCannotEat(entries[index].value) ? pickFrom(item['dietary'], dietaryOptions) : const [],
          likeFoods: foodsFrom(item['likeFoods']),
          dislikeFoods: foodsFrom(item['dislikeFoods']),
        );
      }
      return result;
    } catch (e) {
      debugPrint('AI 메모 해석 실패, 메모 없이 진행: $e');
      return const {};
    }
  }

  /// ① 모임 정리 + 기준이 다른 세 코스 기획 (1번 호출).
  /// [members]: 참여자마다 설문 요약 한 줄 (주인공이면 앞에 표시). [criteria]: 코스 id → 기준 설명.
  /// [slots]: 방장이 정한 칸 순서 (세 코스 모두 같다). 실패하면 null (기존 점수 계산으로 만든다).
  /// [cafeKind]: 모두의 답을 합친 카페 종류 ('동네' / '프랜차이즈', 없으면 상관없음. GroupRecommendService.cafeKindFor)
  /// [extraRules]: 이 모임에만 더하는 규칙 줄 (모두의 자리 조건에 맞춘 검색어 규칙, [AiCourseService.conditionQueryRule]).
  ///   비었으면 술집 칸 검색어 예만 넣는다.
  Future<GroupPlan?> planCourses({
    required List<String> members,
    required String meeting,
    required List<String> slots,
    required Map<String, String> criteria,
    String? cafeKind,
    String extraRules = '',
  }) async {
    final kinds = slots.toSet().toList();
    final schema = Schema.object(properties: {
      'summary': Schema.string(description: '이 모임 정리 (누구 생일인지, 공통 취향, 못 먹는 것 등), 80자 이내'),
      'courses': Schema.array(
        items: Schema.object(properties: {
          'id': Schema.enumString(enumValues: criteria.keys.toList()),
          'concept': Schema.string(description: '이 기준에 맞춘 코스 콘셉트 한 줄'),
          'queries': Schema.object(
            properties: {
              for (final slot in kinds)
                slot: Schema.array(
                  items: Schema.string(),
                  description: '$slot 칸의 카카오 장소 검색어 2~3개',
                ),
            },
            optionalProperties: kinds,
          ),
        }),
      ),
    });

    final prompt = '''
친구 모임의 코스 후보 ${criteria.length}개를 기획해 줘. 먼저 모임을 정리하고, 코스마다 아래 기준을 따라.

약속: $meeting
코스 순서 (세 코스 모두 같음): ${slots.join(' → ')}

참여자:
${members.join('\n')}

코스 기준:
${criteria.entries.map((e) => '${e.key}: ${e.value}').join('\n')}

규칙:
- 세 코스는 서로 다른 느낌이 나게 검색어를 정해. 같은 검색어를 되풀이하지 마.
- 검색어는 카카오맵에서 가게를 찾을 짧은 말 (2~10자). 동네 이름이나 가게 이름은 넣지 마. 예: "한정식", "루프탑 카페", "보드게임카페"
- 식사 검색어는 참여자들이 고른 음식에서, 활동 검색어는 참여자들이 고른 하고 싶은 활동에서 정해 (고른 게 있으면).
- A(모두의 취향)는 한 사람 취향으로 쏠리지 않게, 음식을 고른 사람마다 그 사람이 고른 음식이 검색어에 하나는 들어가게 해.
- 세 코스를 합쳐서 모든 참여자가 고른 음식이나 하고 싶은 활동이 적어도 한 번은 들어가게 나눠. 다른 사람과 겹치지 않는 취향을 가진 사람을 빠뜨리지 마.
- 누가 피하고 싶다고 한 곳(예: 시끄러운 곳 → 오락실·노래방·볼링장)은 A 코스 검색어에 넣지 마.
- 못 먹는 음식, 먹기 싫은 음식, 피하고 싶은 것은 검색어에 넣지 마.
${AiCourseService.activityRules}
- 식사 칸은 음식점만이야. 술집·이자카야·와인바 같은 곳은 술집 칸에만 넣어.
- 모임 정리(summary)는 사람마다 다른 취향을 뭉뚱그리지 말고 사실대로 써 (예: "민지는 룸 있는 식당, 준호는 왁자지껄한 술집을 원해요").
  모두가 고르지 않은 걸 "모두"라고 하지 마. 못 먹는 것은 빠짐없이 적어.
${extraRules.isNotEmpty ? extraRules : kinds.contains('술집') ? '- 술집 칸(2차) 검색어 예: "와인바", "이자카야", "요리주점", "칵테일바".\n' : ''}${cafeKind == null || !kinds.contains('카페') ? '' : AiCourseService.cafeQueryRule(cafeKind).replaceFirst('카페 칸은', '모두의 답을 합쳐 카페 칸은')}- 정리와 콘셉트에 참여자 정보에 없는 사실을 지어내지 마.
''';

    try {
      final json = await GeminiService.generateJson(prompt, schema: schema, systemInstruction: _system);
      final courses = <GroupCoursePlan>[];
      for (final item in (json['courses'] as List<dynamic>? ?? [])) {
        if (item is! Map<String, dynamic>) continue;
        final id = item['id']?.toString() ?? '';
        if (!criteria.containsKey(id) || courses.any((c) => c.id == id)) continue;
        final raw = item['queries'] as Map<String, dynamic>? ?? {};
        courses.add(GroupCoursePlan(
          id: id,
          concept: item['concept']?.toString().trim() ?? '',
          queries: {
            for (final slot in kinds)
              slot: [
                for (final q in (raw[slot] as List<dynamic>? ?? []))
                  if (q.toString().trim().isNotEmpty && q.toString().trim().length <= 20) q.toString().trim(),
              ].take(3).toList(),
          },
        ));
      }
      if (courses.isEmpty) return null;
      return GroupPlan(summary: json['summary']?.toString().trim() ?? '', courses: courses);
    } catch (e) {
      debugPrint('AI 모임 기획 실패, 점수 계산으로 진행: $e');
      return null;
    }
  }

  /// ① 모임 정리 + 코스 1개를 위한 칸별 검색어 (1번 호출, 2026-12-03 최종 방식 ②).
  /// 코스 3개를 기획하던 [planCourses] 대신 쓴다. 검색어는 후보를 모으는 말이고, 장소는 코드가 모은 후보의 모든 조합 중
  /// 모두가 덜 아쉬운 것으로 고른다 (GroupConsensus.rankCourses). 그래서 검색어가 모든 참여자의 취향을 덮어야 한다.
  /// [members]: 참여자마다 설문 요약 한 줄. 결과는 코스 하나(id 'A')짜리 [GroupPlan]. 실패하면 null
  /// (칸 기본 검색어와 고른 음식·활동으로 찾는다).
  Future<GroupPlan?> planQueries({
    required List<String> members,
    required String meeting,
    required List<String> slots,
    String? cafeKind,
    String extraRules = '',
  }) async {
    final kinds = slots.toSet().toList();
    final schema = Schema.object(properties: {
      'summary': Schema.string(description: '이 모임 정리 (누구 생일인지, 공통 취향, 못 먹는 것 등), 80자 이내'),
      'concept': Schema.string(description: '코스 콘셉트 한 줄'),
      'queries': Schema.object(
        properties: {
          for (final slot in kinds)
            slot: Schema.array(
              items: Schema.string(),
              description: '$slot 칸의 카카오 장소 검색어 2~4개',
            ),
        },
        optionalProperties: kinds,
      ),
    });

    final prompt = '''
친구 모임의 코스를 짤 장소 후보를 찾으려고 해. 먼저 모임을 정리하고, 칸마다 카카오맵 검색어를 정해 줘.
장소는 코드가 이 검색어로 모은 후보 중에서 모두가 덜 아쉬운 조합으로 고른다. 그래서 검색어는 한 사람의 취향이 아니라 모두의 취향을 덮어야 해.

약속: $meeting
코스 순서: ${slots.join(' → ')}

참여자:
${members.join('\n')}

규칙:
- 칸마다 검색어 2~4개. 음식을 고른 사람마다 그 사람이 고른 음식이 식사 검색어에 하나는 들어가게, 하고 싶은 활동을 고른 사람마다 그 활동이 활동 검색어에 하나는 들어가게 해.
  다른 사람과 겹치지 않는 취향을 가진 사람을 빠뜨리지 마. 주인공이 있으면 주인공의 취향을 먼저 넣어.
- 검색어는 카카오맵에서 가게를 찾을 짧은 말 (2~10자). 동네 이름이나 가게 이름은 넣지 마. 예: "한정식", "루프탑 카페", "보드게임카페"
- 누가 피하고 싶다고 한 곳(예: 시끄러운 곳 → 오락실·노래방·볼링장)은 검색어에 넣지 마.
- 못 먹는 음식, 먹기 싫은 음식, 피하고 싶은 것은 검색어에 넣지 마.
${AiCourseService.activityRules}
- 식사 칸은 음식점만이야. 술집·이자카야·와인바 같은 곳은 술집 칸에만 넣어.
- 모임 정리(summary)는 사람마다 다른 취향을 뭉뚱그리지 말고 사실대로 써 (예: "민지는 룸 있는 식당, 준호는 왁자지껄한 술집을 원해요").
  모두가 고르지 않은 걸 "모두"라고 하지 마. 못 먹는 것은 빠짐없이 적어.
${extraRules.isNotEmpty ? extraRules : kinds.contains('술집') ? '- 술집 칸(2차) 검색어 예: "와인바", "이자카야", "요리주점", "칵테일바".\n' : ''}${cafeKind == null || !kinds.contains('카페') ? '' : AiCourseService.cafeQueryRule(cafeKind).replaceFirst('카페 칸은', '모두의 답을 합쳐 카페 칸은')}- 정리와 콘셉트에 참여자 정보에 없는 사실을 지어내지 마.
''';

    try {
      final json = await GeminiService.generateJson(prompt, schema: schema, systemInstruction: _system);
      final raw = json['queries'] as Map<String, dynamic>? ?? {};
      final queries = {
        for (final slot in kinds)
          slot: [
            for (final q in (raw[slot] as List<dynamic>? ?? []))
              if (q.toString().trim().isNotEmpty && q.toString().trim().length <= 20) q.toString().trim(),
          ].take(4).toList(),
      };
      if (queries.values.every((q) => q.isEmpty)) return null;
      return GroupPlan(
        summary: json['summary']?.toString().trim() ?? '',
        courses: [GroupCoursePlan(id: 'A', concept: json['concept']?.toString().trim() ?? '', queries: queries)],
      );
    } catch (e) {
      debugPrint('AI 모임 검색어 정하기 실패, 칸 기본 검색어로 진행: $e');
      return null;
    }
  }

  /// 후보 제목·한 줄 소개·멤버별 이유. [candidates]: 후보 id → 코스 설명 줄 (사람은 [alias]의 번호로),
  /// [members]: userId → 취향 요약. 실패하면 빈 결과(기존 제목 유지).
  /// AI에게는 이름 대신 번호(m1 …)만 보내고, 답에 번호가 나오면 이름으로 되돌린다 (2026-12-09 개인정보, [MemberAlias]).
  /// 후보가 하나면(2026-12-03 최종 방식의 처음 코스) 사람마다 '너를 위해 넣은 곳'을 먼저 쓰게 한다.
  Future<Map<String, GroupCandidateText>> explainCandidates({
    required Map<String, String> candidates,
    required Map<String, String> members,
    required MemberAlias alias,
    String wordingRules = '',
    Map<String, String> places = const {},
  }) async {
    if (candidates.isEmpty) return const {};

    final memberIds = members.keys.toList();
    final labels = [for (final id in memberIds) alias.label(id)];

    final schema = Schema.object(properties: {
      'candidates': Schema.array(
        items: Schema.object(properties: {
          'id': Schema.enumString(enumValues: candidates.keys.toList()),
          'title': Schema.string(description: '코스 제목, 20자 이내'),
          'summary': Schema.string(description: '한 줄 소개, 40자 이내'),
          'reasons': Schema.array(
            items: Schema.object(properties: {
              'member': Schema.enumString(enumValues: labels),
              'reason': Schema.string(description: '이 사람에게 맞는 점이나 아쉬운 점, 30자 이내'),
            }),
          ),
        }),
      ),
      if (places.isNotEmpty)
        'places': Schema.array(
          items: Schema.object(properties: {
            'name': Schema.enumString(enumValues: places.keys.toList()),
            'line': Schema.string(description: '이 장소가 어떤 곳인지 한 줄, 25자 이내, 명사로 끝'),
          }),
        ),
    });

    final prompt = '''
친구 모임의 후보 코스야. 후보마다 제목, 한 줄 소개, 참여자별 한 줄 이유를 써 줘.
술을 피하는 사람이 있어도 누구인지 드러나게 쓰지 마. 술자리 이야기는 쓰지 마.

참여자:
${[for (var i = 0; i < memberIds.length; i++) '${labels[i]}: ${members[memberIds[i]]!}'].join('\n')}

후보 (사람별 표시는 화면에 그대로 보이는 말이고, 괄호 안은 무엇이 맞고 아쉬운지야):
${candidates.entries.map((e) => '[${e.key}] ${e.value}').join('\n')}

규칙:
- 참여자별 이유는 그 사람의 표시와 같은 방향으로 써. '조금 아쉬워요'면 아쉬운 점을 먼저(좋은 점은 "~지만"으로 덧붙여도 돼),
  '괜찮아요'·'잘 맞아요'면 맞는 점을 먼저. 표시와 반대되는 말(예: '조금 아쉬워요'인데 "좋아요"만)을 쓰지 마.
- 이유는 "~예요/~어요"로 끝나는 30자 이내 한 문장. 괄호 안에 없는 사실은 지어내지 마.
- 괄호 안 '직접 요청해서 바꾼 칸'은 그 사람이 직접 요청해서 바꾼 칸이야. 그 칸은 아쉽다고 쓰지 말고 요청대로 바꾼 점을 먼저 써
  (예: "요청한 대로 점심을 돈가스로 바꿨어요").
- 괄호 안 '코스에 없는 것'은 그 사람이 골랐지만 이 코스에는 없는 활동이야. 코스에 있는 것처럼 쓰지 마.
- 참여자에 '중요한 칸 순서'가 있으면 맨 앞 칸이 그 사람에게 가장 중요한 칸이야. 그 칸이 맞으면 그 점을 먼저 써
  (예: "가장 중요하게 고른 카페는 디저트 맛집으로 맞췄어요").
- 제목·소개는 위에 적힌 실제 장소로만 써. 없는 장소·활동(예: 오락실인데 '전시')을 말하지 마.
${candidates.length > 1 ? '- 세 제목은 서로 다른 낱말로 시작하게, 후보끼리 차이(음식·활동·분위기)가 드러나게. 동네 이름만 바꾼 비슷한 제목 금지.' : '- 이 코스는 모두가 덜 아쉽게 고른 코스 하나야. 참여자별 이유는 그 사람을 위해 넣은 곳(맞는 칸)을 먼저 써 (예: "양식을 골라서 파스타집을 넣었어요"). 맞는 칸이 없으면 아쉬운 점을 써.'}
${places.isEmpty ? '' : '''
장소 정보 (업종 / 별점 / 확인한 정보·후기 일부):
${places.entries.map((e) => '- ${e.key}: ${e.value}').join('\n')}

places에는 장소마다 그곳이 어떤 곳인지 한 줄을 써 줘 (코스 카드의 장소 이름 아래에 보여).
- 25자 이내, 명사로 끝나게 (예: "히레카츠·치즈카츠가 인기인 돈가스집", "디저트가 많은 아늑한 동네 카페").
- 위 장소 정보에 있는 사실(업종, 후기에 나온 메뉴·자리·분위기)로만 써. 메뉴·분위기를 지어내지 마. 정보가 적으면 업종으로 짧게.
- 따옴표·후기 원문을 그대로 옮기지 말고, 참여자 이야기나 '추천해요' 같은 말은 쓰지 마.
'''}
$wordingRules
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: _system,
      );

      // 장소 한 줄 (모든 후보가 같이 쓴다. 따옴표는 뗀다)
      final placeLines = <String, String>{};
      for (final p in (json['places'] as List<dynamic>? ?? [])) {
        if (p is! Map<String, dynamic>) continue;
        final name = p['name']?.toString() ?? '';
        final line = (p['line']?.toString() ?? '').replaceAll(RegExp(r'["“”]'), '').trim();
        if (places.containsKey(name) && line.isNotEmpty && line.length <= 40) placeLines[name] = alias.restore(line);
      }

      final result = <String, GroupCandidateText>{};
      for (final item in (json['candidates'] as List<dynamic>? ?? [])) {
        if (item is! Map<String, dynamic>) continue;
        final id = item['id']?.toString() ?? '';
        if (!candidates.containsKey(id)) continue;

        final reasons = <String, String>{};
        for (final r in (item['reasons'] as List<dynamic>? ?? [])) {
          if (r is! Map<String, dynamic>) continue;
          final index = labels.indexOf(r['member']?.toString() ?? '');
          final text = alias.restore(r['reason']?.toString().trim() ?? '');
          if (index >= 0 && text.isNotEmpty) reasons[memberIds[index]] = text;
        }

        result[id] = GroupCandidateText(
          title: alias.restore(item['title']?.toString().trim() ?? ''),
          summary: alias.restore(item['summary']?.toString().trim() ?? ''),
          reasons: reasons,
          placeLines: placeLines,
        );
      }
      return result;
    } catch (e) {
      debugPrint('AI 후보 설명 실패, 기본 제목으로 진행: $e');
      return const {};
    }
  }
}
