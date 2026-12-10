import '../data/activity_catalog.dart';
import '../data/food_catalog.dart';
import '../models/group_opinion.dart';
import 'course_api_service.dart';
import 'place_conditions.dart';

/// 모임 'AI에게 수정 요청하기'에서 칩으로 고른 요청 하나 (2026-12-08 B안: 말 대신 칩으로 고르기).
/// 말로 요청하면 AI가 엉뚱한 검색어를 만들어 반영되지 않는 일이 많았다 (파스타를 바랐는데 돈가스집, 쇼핑을 바랐는데
/// 20~40분짜리 소품샵 한 곳). 그래서 앱이 찾는 법과 맞는지 확인하는 법을 이미 아는 값(음식 표·활동 표·자리 조건)으로만 받는다.
/// 말로 해도 AI는 이 값 중 하나를 고를 뿐이고, 사람이 칩으로 한 번 확인한 뒤 남긴다.
/// - [value] 식사: 음식 갈래·세부 ([FoodCatalog]. 예: 양식, 파스타)
/// - [value] 활동: 대분류·하위 ([ActivityCatalog]. 예: 구경·쇼핑, 백화점·쇼핑몰)
/// - [value] 카페·술집: [cafeValues]·[barValues] (업종으로 가를 수 있는 자리 조건과 '다른 곳')
class RequestPick {
  final String slot;
  final String value;

  const RequestPick(this.slot, this.value);

  /// 카페 칸 칩 (후기로만 알 수 있는 콘센트·카공은 받지 않는다: 요청을 받을 때 후기를 읽지 않아 지킬 수 없다)
  static const cafeValues = ['디저트 맛집', '넓은 자리', '다른 카페'];

  /// 술집 칸 칩 (단체석은 후기로만 알 수 있어 받지 않는다)
  static const barValues = ['조용한 바', '왁자지껄', '다른 술집'];

  /// 사람에게 보이는 이름 (예: "양식 · 파스타", "구경·쇼핑", "백화점·쇼핑몰", "디저트 맛집")
  String get phrase {
    if (slot == '식사' && FoodCatalog.kind(value) != null) {
      final group = FoodCatalog.groupOf(value)?.name;
      if (group != null) return '$group · $value';
    }
    return value;
  }

  /// 못 찾았다고 알릴 때 쓰는 이름 (예: "파스타 가게", "백화점", "디저트 카페")
  String get noun => switch (slot) {
        '식사' => '$value 가게',
        '활동' => ActivityCatalog.kind(value)?.noun ?? '$value 할 곳',
        _ => const {
              '디저트 맛집': '디저트 카페',
              '넓은 자리': '넓은 카페',
              '왁자지껄': '왁자지껄한 술집',
            }[value] ??
            value,
      };

  /// '다른 카페'·'다른 술집': 종류를 정하지 않고 그 칸의 다른 곳
  bool get anyOther => value == '다른 카페' || value == '다른 술집';

  @override
  bool operator ==(Object other) => other is RequestPick && other.slot == slot && other.value == value;

  @override
  int get hashCode => Object.hash(slot, value);

  @override
  String toString() => 'RequestPick($slot, $value)';

  /// 칸을 고른 뒤 처음 보여 주는 칩 (식사·활동은 갈래, 카페·술집은 고르면 바로 남기는 값)
  static List<String> firstChoices(String slot) => switch (slot) {
        '식사' => FoodCatalog.groupNames,
        '활동' => ActivityCatalog.groupNames,
        '카페' => cafeValues,
        '술집' => barValues,
        _ => const [],
      };

  /// 갈래 안의 세부 (없으면 빈 목록: 그 갈래를 고르면 바로 남긴다. 예: 샐러드, 영화)
  static List<String> kindsOf(String slot, String group) => switch (slot) {
        '식사' => [for (final k in FoodCatalog.group(group)?.kinds ?? const <FoodKind>[]) k.label],
        '활동' => [for (final k in ActivityCatalog.group(group)?.kinds ?? const <ActivityKind>[]) k.label],
        _ => const [],
      };

  /// 값이 속한 갈래 (세부면 그 갈래, 갈래면 그대로, 카페·술집이나 표에 없으면 null)
  static String? groupOf(String slot, String value) => switch (slot) {
        '식사' => FoodCatalog.groupOf(value)?.name,
        '활동' => ActivityCatalog.groupOf(value)?.name,
        _ => null,
      };

  /// 이 칸에 고를 수 있는 모든 값 (갈래와 세부)
  static List<String> valuesOf(String slot) => [
        for (final g in firstChoices(slot)) ...[g, ...kindsOf(slot, g)],
      ];

  /// 카카오 검색어. 활동은 [at](그 칸 도착 시각)에 대부분 닫는 검색어를 뺀다 (엔진과 같은 규칙,
  /// [CourseApiService.activityQueryClosedAt]: 저녁 17:30부터 전시·공방, 밤 20시부터 소품샵·팝업·백화점).
  /// '다른 카페'·'다른 술집'은 빈 목록 (그 칸 기본 검색어로 찾는다).
  List<String> queries({DateTime? at}) => switch (slot) {
        '식사' => FoodCatalog.searchTerms(value),
        '활동' => [
            for (final q in ActivityCatalog.queriesFor(value))
              if (at == null || !CourseApiService.activityQueryClosedAt(q, at)) q,
          ],
        '카페' || '술집' => PlaceConditions.extraQueries(slot, value),
        _ => const [],
      };

  /// 찾은 곳(카카오 업종 [categoryName], 이름 [name])이 고른 것에 맞는지. 맞는 곳만 후보로 둔다
  /// (파스타를 골랐는데 돈가스집이, 백화점·쇼핑몰을 골랐는데 소품샵이 후보에 들어가지 않게).
  /// 넓은 자리·다른 곳처럼 업종으로 가를 수 없는 것은 그 검색어로 찾은 곳을 그대로 쓴다.
  bool matches(String categoryName, String name) => switch (slot) {
        '식사' => FoodCatalog.matches(value, categoryName, name),
        '활동' => ActivityCatalog.matchesValue(value, categoryName, name),
        '카페' || '술집' => PlaceConditions.fitsByCategory(slot, value, categoryName, name: name) ?? true,
        _ => false,
      };

  /// 활동 칸 [at]에 대부분 닫아서 찾지 않는 값인지 (그 값의 검색어가 모두 닫는 시각이면). 요청 창에서 흐리게 한다.
  static bool closedAt(String slot, String value, DateTime? at) {
    if (slot != '활동' || at == null) return false;
    final all = ActivityCatalog.queriesFor(value);
    return all.isNotEmpty && all.every((q) => CourseApiService.activityQueryClosedAt(q, at));
  }

  /// 활동 하위의 머무는 시간 (분. 하위가 아니면 null). 요청 창에서 칸 시간과 견주게 칩에 쓴다
  static (int, int)? stayOf(String slot, String value) => slot == '활동' ? ActivityCatalog.kind(value)?.stay : null;

  /// 말에 이름이 나온 칸 (코스에 있는 칸 중 하나만 나왔을 때만, 아니면 null)
  static String? slotNamedIn(String text, Set<String> inCourse) {
    final named = <String>{
      if (text.contains('카페')) '카페',
      if (RegExp(r'술집|2차|이자카야|와인바').hasMatch(text)) '술집',
      if (RegExp(r'식당|식사|밥집|맛집|저녁|점심').hasMatch(text)) '식사',
      if (RegExp(r'활동|놀거리|놀 곳').hasMatch(text)) '활동',
    }.where(inCourse.contains).toSet();
    return named.length == 1 ? named.first : null;
  }

  /// "고기 말고 파스타", "돈가스는 싫어"처럼 바라지 않는 낱말 (그 낱말은 고를 값을 찾을 때 뺀다)
  static final _notWanted = RegExp(r'\S+\s*(말고|빼고|대신|아니고|아닌|싫)');

  /// 말에 든 낱말로 칩 값을 찾는다 (AI가 답하지 못할 때. 칸마다 하나, 세부가 갈래보다 먼저).
  /// 말에 칸 이름이 하나 나오면 그 칸부터 보고, 거기서 못 찾으면 코스의 모든 칸을 본다.
  /// 예: "고기 말고 파스타" → 식사 파스타, "쇼핑하는 곳으로" → 활동 구경·쇼핑, "카페는 디저트가 맛있는 곳으로" → 카페 디저트 맛집
  static List<RequestPick> fromWords(String text, Iterable<String> slots) {
    final wanted = text.replaceAll(_notWanted, ' ');
    final course = slots.toList();
    final named = slotNamedIn(wanted, course.toSet());
    if (named != null) {
      final pick = _pickIn(named, wanted);
      if (pick != null) return [pick];
    }
    return [
      for (final slot in course)
        if (_pickIn(slot, wanted) case final pick?) pick,
    ];
  }

  static RequestPick? _pickIn(String slot, String text) {
    bool has(String word) => word.length >= 2 && text.contains(word);
    List<String> parts(String label) => label.split(RegExp(r'[·\s]+'));
    switch (slot) {
      case '식사':
        for (final g in FoodCatalog.groups) {
          for (final k in g.kinds) {
            if ([...parts(k.label), ...k.words].any(has)) return RequestPick(slot, k.label);
          }
        }
        for (final g in FoodCatalog.groups) {
          if (has(g.name)) return RequestPick(slot, g.name);
        }
      case '활동':
        // 하위 이름 중 대분류 이름과 같은 낱말(전시·미술관의 '전시')은 대분류를 고른 것으로 본다
        for (final g in ActivityCatalog.groups) {
          for (final k in g.kinds) {
            final words = [...parts(k.label), ...k.words].where((w) => !parts(g.name).contains(w));
            if (words.any(has)) return RequestPick(slot, k.label);
          }
        }
        for (final g in ActivityCatalog.groups) {
          if ([...parts(g.name), ...g.words].any(has)) return RequestPick(slot, g.name);
        }
      case '카페':
        if (RegExp(r'디저트|케이크|케잌|빵|베이커리|베이글|도넛|타르트').hasMatch(text)) return const RequestPick('카페', '디저트 맛집');
        if (RegExp(r'넓|대형|큰 카페|자리 많').hasMatch(text)) return const RequestPick('카페', '넓은 자리');
      case '술집':
        if (RegExp(r'조용').hasMatch(text)) return const RequestPick('술집', '조용한 바');
        if (RegExp(r'왁자|시끌|신나').hasMatch(text)) return const RequestPick('술집', '왁자지껄');
    }
    return null;
  }
}

/// 말로 한 요청을 칩 값으로 바꾼 것: 고른 값들, 칸을 빼거나 더하거나 순서를 바꾸려는 말인지
typedef RequestUnderstanding = ({List<RequestPick> picks, bool structure});

/// 칩으로 고른 요청을 받은 결과: 받은 요청(없으면 빈 목록)과 코드가 정한 답 한 줄
typedef RequestTaken = ({List<GroupRequest> added, String reply});
