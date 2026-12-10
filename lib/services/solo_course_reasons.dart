import '../models/models.dart';
import 'course_api_service.dart';
import 'group_course_reasons.dart';
import 'visit_service.dart';

/// 상황별 추천 결과의 'AI가 이렇게 짠 이유' 띠와 창 (2026-12-09).
/// 12/8 모임 대기실에 넣은 가독성 C안(요약 먼저 + 코스 위 띠 + 주의는 카드 배지)을 상황별 결과 화면에도 쓴다.
/// - 코스 위에 흩어져 있던 안내(주황 안내 상자의 여러 줄, 아쉬웠던 곳 상자, 알레르기 한 줄)를
///   '이유'와 '가기 전에 확인할 것'으로 나눠 [GroupCourseReasons]와 같은 띠·창·배지로 보여 준다.
/// - 안내 문장은 코스에 붙은 것([RecommendedCourse.notice]) 그대로 설명에 쓰고 짧은 제목·배지만 붙인다. 새로 지어내는 말은 없다.
/// - 띠 아랫줄은 코스를 바꾼 이유를 먼저 두 개까지. 이유가 없으면 AI의 한 줄 소개([RecommendedCourse.summary]).
class SoloCourseReasons {
  SoloCourseReasons._();

  /// AI가 짜지 않은 코스(AI가 실패해서 코드가 고른 코스)의 제목. 'AI 맞춤 코스' 글자를 숨기는 것과 같은 기준
  static const String plainTitle = '코스를 이렇게 짠 이유';

  /// 띠와 창의 제목
  static String titleFor(RecommendedCourse course) => course.aiGenerated ? GroupCourseReasons.title : plainTitle;

  /// 알레르기 주의 문장 (예전 결과 화면의 식사 장소 위 한 줄과 같은 말)
  static const String dietaryText = '알레르기 성분은 메뉴에서 직접 확인해 주세요';

  /// 창에 보이는 이유 (순서대로): 날씨 → 구성 바꿈 → 대신 넣은 곳 → 빠진 칸 → 멀리까지 찾음 → 같은 곳 다시 → 아쉬웠던 곳 뺌
  /// → 잠깐 들를 곳 → 그 밖의 안내
  static List<CourseReason> reasonsOf(RecommendedCourse course) {
    final all = [for (final line in _lines(course)) _classify(line, course.stops)];
    const order = [
      CourseReasonKind.weather,
      CourseReasonKind.notice,
      CourseReasonKind.swap,
      CourseReasonKind.missing,
      CourseReasonKind.far,
      CourseReasonKind.repeat,
    ];
    final skipped = course.skippedPlaces;
    return [
      // 2026-12-10 사용자 지적 ("이유에 알레르기 주의밖에 없어, 왜 그렇게 짰는지 이유가 적혀 있어야지"):
      // 안내는 바꾼 일(날씨·대신 넣은 곳 등)만 적어서, 그대로 잘 짜인 코스는 이유 창이 비었다. 장소마다 고른 이유를 맨 앞에.
      ...placeReasons(course.stops),
      for (final kind in order) ...all.where((r) => r.kind == kind),
      if (skipped.isNotEmpty)
        CourseReason(
          kind: CourseReasonKind.skipped,
          title: '지난번 아쉬웠던 곳 뺌',
          brief: '아쉬웠던 곳 뺌',
          text: VisitRules.skippedNotice(skipped),
          actionLabel: '관리',
        ),
      ...all.where((r) => r.kind == CourseReasonKind.quickStop),
      ...all.where((r) => r.kind == CourseReasonKind.other),
    ];
  }

  /// 가기 전에 확인할 것: 안내에 있던 주의(웨이팅·영업시간·예산)를 코스에 붙은 차례대로, 못 먹는 음식을 골랐으면 맨 끝에 알레르기
  static List<CourseReason> cautionsOf(RecommendedCourse course, {required bool dietary}) => [
        for (final line in _lines(course))
          if (_classify(line, course.stops) case final r when r.isCaution) r,
        if (dietary)
          const CourseReason(
            kind: CourseReasonKind.caution,
            title: '알레르기 확인',
            text: dietaryText,
            badge: '알레르기 확인',
            badgeSlots: GroupCourseReasons.eatingSlots,
          ),
      ];

  /// 띠 아랫줄: 바꾼 이유 두 개까지 ([GroupCourseReasons.preview]). 없으면 AI의 한 줄 소개, 그것도 없으면 첫 장소를 고른 이유
  static String preview(RecommendedCourse course, List<CourseReason> reasons) {
    final picked = GroupCourseReasons.preview(reasons);
    if (picked.isNotEmpty) return picked;
    final summary = course.summary.trim().split('\n').first.trim();
    if (summary.isNotEmpty) return summary;
    return reasons.where((r) => r.kind == CourseReasonKind.mine).firstOrNull?.text ?? '';
  }

  /// 장소마다 고른 이유 (2026-12-10). AI가 쓴 이유([CourseStop.reason])가 있으면 그대로,
  /// 없으면(AI가 못 고르고 코드가 고른 곳) 확인한 Google 평점·리뷰로 한 줄. 둘 다 없으면 그 장소는 넣지 않는다.
  static List<CourseReason> placeReasons(List<CourseStop> stops) => [
        for (final s in stops)
          if (_placeReasonText(s) case final text?)
            CourseReason(
              kind: CourseReasonKind.mine,
              title: '${s.category} · ${s.name}',
              text: text,
            ),
      ];

  static String? _placeReasonText(CourseStop s) {
    final reason = s.reason.trim();
    if (reason.isNotEmpty) return reason;
    final rating = s.rating;
    if (rating != null && rating > 0 && s.ratingCount > 0) {
      return '카카오맵 평점 ${rating.toStringAsFixed(1)}(리뷰 ${s.ratingCount}개)로 근처에서 평이 좋은 곳이라 골랐어요';
    }
    // Google에 없는 가게는 카카오맵 평점·리뷰 장점 (2026-12-10)
    final parts = s.verified.split(' · ').map((p) => p.trim()).toList();
    final kakaoRating = parts.where((p) => p.startsWith(CourseApiService.kakaoRatingPrefix)).firstOrNull;
    final strengths = parts.where((p) => p.startsWith(CourseApiService.kakaoStrengthPrefix)).firstOrNull;
    if (kakaoRating != null || strengths != null) {
      final m = kakaoRating == null ? null : RegExp(r'([\d.]+)\((\d+)\)').firstMatch(kakaoRating);
      final head = m == null ? '카카오맵 리뷰에서' : '카카오맵 평점 ${m.group(1)}(리뷰 ${m.group(2)}개)이고';
      final tail = strengths == null
          ? ' 근처에서 평이 좋은 곳이라 골랐어요'
          : ' ${strengths.substring(CourseApiService.kakaoStrengthPrefix.length)} 평이 많아서 골랐어요';
      return '$head$tail';
    }
    return null;
  }

  /// 띠를 보여 줄지: 이유·AI 소개·주의 중 하나라도 있으면
  static bool hasAny(RecommendedCourse course, List<CourseReason> reasons, List<CourseReason> cautions) =>
      reasons.isNotEmpty || cautions.isNotEmpty || course.summary.trim().isNotEmpty;

  /// 장소 카드 배지 (주의가 먼저, 두 개까지. [GroupCourseReasons.badgesOf])
  static List<List<StopBadgeSpec>> badgesFor(
    List<CourseStop> stops,
    List<CourseReason> reasons,
    List<CourseReason> cautions,
  ) =>
      GroupCourseReasons.badgesOf([for (final s in stops) (name: s.name, category: s.category)], reasons, cautions);

  static List<String> _lines(RecommendedCourse course) => [
        for (final line in course.notice.split('\n'))
          if (line.trim().isNotEmpty) line.trim(),
      ];

  // ── 안내 한 줄을 이유·주의로 나눈다. 문장은 CourseApiService가 만드는 말 그대로다 (courseNotices·missingSlotsNotice 등) ──

  static final RegExp _repeat = RegExp(r'^(.+?)[은는] 근처에 다른 곳이 없어서 같은 곳을 다시 넣었어요');
  static final RegExp _busy = RegExp(r'웨이팅 후기가 많은 (.+?)(?:이|가) 들어갔어요');
  static final RegExp _foodKind = RegExp(r'^근처에서 .+ 가게를 찾지 못해서 다른 .+ 가게로 골랐어요');
  static final RegExp _foodRank = RegExp(r'^1순위 .+ 가게가 근처에 마땅치 않아 (?:(\d)순위인|직접 적은) ');
  static final RegExp _activityClosed = RegExp(r'^(?:밤|저녁)에는 .+ 장소가 대부분 닫아서');
  static final RegExp _activitySameGroup = RegExp(r'^근처에 .+ 없어서 같은 .+ 중에서 .+ 골랐어요');
  static final RegExp _long = RegExp(r'^(.+?)[은는] 2시간쯤 걸려서 이번 코스 시간에는 넣지 못했어요');
  static final RegExp _reopen = RegExp(r'^(.+?)[은는] 바뀐 시간에 문을 닫았을 수 있어요');
  /// 다른 동네 가게까지 탈것으로 간 코스 ([CourseApiService.awayStartNotice], 2026-12-09)
  static final RegExp _awayStart =
      RegExp(r'^(.+?)까지는 (?:대중교통|택시|차)(?:으로|로) 가고, (.+?)[은는] 그 근처에서 걸어서 갈 곳으로 골랐어요');

  /// 받침이 있으면 '을', 없으면 '를'
  static String _object(String word) {
    if (word.isEmpty) return '를';
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return '를';
    return (code - 0xAC00) % 28 == 0 ? '를' : '을';
  }

  static final RegExp _pricey = RegExp(r'^근처에 예산에 맞는 (.+?)(?:이|가) 없어서 예산보다 비쌀 수 있는 곳을 넣었어요');

  static CourseReason _classify(String line, List<CourseStop> stops) {
    if (GroupCourseReasons.weatherReason(line) case final r?) return r;
    if (GroupCourseReasons.missingReason(line) case final r?) return r;
    if (_awayStart.firstMatch(line) case final m?) {
      final rest = m.group(2)!;
      return CourseReason(
        kind: CourseReasonKind.notice,
        title: '고른 가게 근처에서 골랐어요',
        brief: '고른 가게 근처에서 $rest${_object(rest)} 골랐어요',
        text: line,
        badge: '고른 곳',
        place: m.group(1),
        badgeAccent: true,
      );
    }
    if (CourseApiService.isQuickStopNotice(line)) {
      return CourseReason(kind: CourseReasonKind.quickStop, title: '잠깐 들를 곳', text: line);
    }
    if (line.startsWith('이 동네는 가게가 적어서')) {
      return CourseReason(kind: CourseReasonKind.far, title: '조금 멀리까지 찾음', text: line);
    }
    if (line.startsWith('밤 늦게는 연 카페가 적어서')) {
      return CourseReason(kind: CourseReasonKind.notice, title: '카페 대신 술집으로', text: line);
    }
    if (_repeat.hasMatch(line)) {
      return CourseReason(kind: CourseReasonKind.repeat, title: '같은 곳 다시 넣음', text: line);
    }
    if (_long.firstMatch(line)?.group(1) case final names?) {
      return CourseReason(
        kind: CourseReasonKind.missing,
        title: '$names${GroupCourseReasons.topic(names)} 못 넣음',
        text: line,
      );
    }
    if (_foodRank.firstMatch(line) case final m?) {
      final label = m.group(1) == null ? '직접 적은 음식' : '${m.group(1)}순위 음식';
      return CourseReason(
        kind: CourseReasonKind.swap,
        title: '1순위 대신 $label',
        text: line,
        badge: label,
        badgeSlots: const {'식사'},
      );
    }
    if (_foodKind.hasMatch(line) || line.startsWith('근처에서 고른 음식(')) {
      return CourseReason(
        kind: CourseReasonKind.swap,
        title: '고른 음식 대신 넣은 곳',
        brief: '대신 고른 음식',
        text: line,
        badge: '대신 넣은 곳',
        badgeSlots: const {'식사'},
      );
    }
    if (_activityClosed.hasMatch(line) ||
        _activitySameGroup.hasMatch(line) ||
        line.startsWith('근처에서 고른 활동(')) {
      return CourseReason(
        kind: CourseReasonKind.swap,
        title: '고른 활동 대신 넣은 곳',
        brief: '대신 넣은 활동',
        text: line,
        badge: '대신 넣은 곳',
        badgeSlots: const {'활동'},
      );
    }
    // ── 주의 ──
    if (_busy.firstMatch(line)?.group(1) case final place?) {
      return CourseReason(
        kind: CourseReasonKind.caution,
        title: '웨이팅이 길 수 있어요',
        text: line,
        badge: '웨이팅 많음',
        place: place,
      );
    }
    if (line.startsWith('영업시간을 확인하지 못한 곳이 있어요')) {
      return CourseReason(
        kind: CourseReasonKind.caution,
        title: '영업시간 확인',
        text: line,
        badge: '영업시간 확인',
        badgePlaces: _labeled(stops, CourseApiService.hoursUnknownLabel),
      );
    }
    if (_reopen.firstMatch(line)?.group(1) case final names?) {
      return CourseReason(
        kind: CourseReasonKind.caution,
        title: '영업시간 확인',
        text: line,
        badge: '영업시간 확인',
        badgePlaces: names.split('·').map((n) => n.trim()).toSet(),
      );
    }
    if (_pricey.firstMatch(line)?.group(1) case final slots?) {
      final places = _labeled(stops, CourseApiService.overBudgetLabel);
      return CourseReason(
        kind: CourseReasonKind.caution,
        title: '예산보다 비쌀 수 있어요',
        text: line,
        badge: '예산 넘을 수 있음',
        badgePlaces: places,
        // 확인한 정보가 없는 코스(예전에 만든 코스 등)는 안내에 적힌 칸에
        badgeSlots: places.isEmpty ? slots.split('·').map((s) => s.trim()).toSet() : const {},
      );
    }
    return CourseReason(kind: CourseReasonKind.other, title: '알아 둘 것', text: line);
  }

  /// 코스를 만들 때 확인한 정보에 [label]이 붙은 장소 이름
  static Set<String> _labeled(List<CourseStop> stops, String label) => {
        for (final s in stops)
          if (s.verified.contains(label)) s.name,
      };
}
