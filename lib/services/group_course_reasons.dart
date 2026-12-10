import '../models/group.dart';
import 'course_api_service.dart';

/// 이유·주의 한 가지의 종류 (창의 아이콘과 띠 미리 보기 순서를 정한다).
/// [far]·[repeat]·[skipped]는 상황별 추천 결과에만 나온다 ([SoloCourseReasons], 2026-12-09)
enum CourseReasonKind { taste, mine, weather, notice, swap, missing, far, repeat, skipped, quickStop, kept, other, caution }

/// 'AI가 이렇게 짠 이유' 창의 한 줄: 짧은 제목 + 설명 (+ 카드에 붙일 배지)
class CourseReason {
  final CourseReasonKind kind;

  /// 창에 보이는 짧은 제목 (예: '비 예보라 실내로', '모두에게 지킨 것')
  final String title;

  /// 띠 아랫줄 미리 보기에 쓰는 더 짧은 말 (없으면 [title])
  final String? brief;

  /// 설명. 코스에 붙어 있던 안내 문장을 그대로 쓴다
  final String text;

  /// 날씨 이유의 날씨 (비 예보·눈 예보·미세먼지·추위·더위). 창의 아이콘을 고를 때 쓴다
  final String? weather;

  /// 장소 카드에 붙일 배지 (예: '대신 넣은 곳', '알레르기 확인'). 없으면 null
  final String? badge;

  /// 배지를 붙일 장소 이름 (안내 문장에 이름이 있을 때)
  final String? place;

  /// 장소 이름이 없는 주의의 배지를 붙일 칸 (못 먹는 음식이 있으면 먹는 곳마다)
  final Set<String> badgeSlots;

  /// 배지를 붙일 장소가 여럿일 때 (예: 영업시간을 확인하지 못한 곳들)
  final Set<String> badgePlaces;

  /// 창의 이 줄 오른쪽 글자 버튼 (예: 아쉬웠던 곳 '관리'). 없으면 null
  final String? actionLabel;

  /// 주의가 아니어도 배지를 주황으로 (다른 동네에서 '고른 곳', 2026-12-09)
  final bool badgeAccent;

  const CourseReason({
    required this.kind,
    required this.title,
    required this.text,
    this.brief,
    this.weather,
    this.badge,
    this.place,
    this.badgeSlots = const {},
    this.badgePlaces = const {},
    this.actionLabel,
    this.badgeAccent = false,
  });

  bool get isCaution => kind == CourseReasonKind.caution;

  @override
  String toString() => '$kind($title: $text)';
}

/// 카드 배지 하나 (주의면 주황)
typedef StopBadgeSpec = ({String label, bool warn});

/// 모임 '우리 코스' 대기실의 'AI가 이렇게 짠 이유' 띠와 창 (2026-12-08 가독성 C안 + 안내 띠, 문구 1번).
/// - 코스 위아래 다섯 군데에 흩어져 있던 안내(모두의 취향·모두에게 지킨 것·구성 바꿈·날씨·대신 넣은 곳·빠진 칸·주의)를
///   '이유'와 '가기 전에 확인할 것'으로 나눠 한곳에 모은다.
/// - 안내 문장은 설명에 그대로 쓰고 짧은 제목·배지만 붙인다. 새로 지어내는 말은 없다 (모두의 취향 줄은 취향 표시 수를 센다).
/// - 누가 그랬는지는 여기서도 밝히지 않는다. '나에게 맞춘 점'은 AI가 나에게 쓴 이유 하나만.
class GroupCourseReasons {
  GroupCourseReasons._();

  static const String title = 'AI가 이렇게 짠 이유';
  static const String cautionTitle = '가기 전에 확인해 주세요';

  /// 못 먹는 음식 주의에 이름이 없으면 배지를 붙이는 칸 (먹는 곳. 디저트 가게는 카페 칸으로 본다)
  static const Set<String> eatingSlots = {'식사', '카페', '술집'};

  /// 창에 보이는 이유 (순서대로): 모두의 취향 → 나에게 맞춘 점 → 날씨 → 구성 바꿈 → 모두에게 지킨 것 → 대신 넣은 곳
  /// → 빠진 칸 → 잠깐 들를 곳 → 그 밖의 안내.
  /// [kept]: 모두에게 지킨 것 ([GroupKeptLine.items]), [myUserId]: AI가 쓴 내 이유를 넣을 때
  static List<CourseReason> reasonsOf(GroupCandidate candidate, {List<String> kept = const [], String? myUserId}) {
    final lines = [
      for (final line in candidate.slotNote.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ];
    final weather = <CourseReason>[];
    final swap = <CourseReason>[];
    final opinion = <CourseReason>[];
    final missing = <CourseReason>[];
    final quick = <CourseReason>[];
    final other = <CourseReason>[];
    for (final line in lines) {
      if (weatherReason(line) case final r?) {
        weather.add(r);
      } else if (opinionSwapReason(line) case final r?) {
        opinion.add(r);
      } else if (_swapReason(line) case final r?) {
        swap.add(r);
      } else if (missingReason(line) case final r?) {
        missing.add(r);
      } else if (CourseApiService.isQuickStopNotice(line)) {
        quick.add(CourseReason(kind: CourseReasonKind.quickStop, title: '잠깐 들를 곳', text: line));
      } else {
        other.add(CourseReason(kind: CourseReasonKind.other, title: '알아 둘 것', text: line));
      }
    }
    final mine = myUserId == null ? '' : (candidate.reasons[myUserId] ?? '').trim();
    final notice = candidate.notice.trim();
    return [
      // 의견을 합쳐 바꾼 곳이 있으면 맨 위에 (2026-12-10 확정 화면 시안)
      ...opinion,
      _tasteReason(candidate.stops),
      if (mine.isNotEmpty) CourseReason(kind: CourseReasonKind.mine, title: '나에게 맞춘 점', text: mine),
      ...weather,
      if (notice.isNotEmpty) CourseReason(kind: CourseReasonKind.notice, title: _noticeTitle(notice), text: notice),
      if (kept.isNotEmpty)
        CourseReason(
          kind: CourseReasonKind.kept,
          title: '모두에게 지킨 것',
          brief: kept.any((k) => k.startsWith('못 먹는 음식')) ? '못 먹는 음식 피함' : kept.first,
          text: kept.join(' · '),
        ),
      ...swap,
      ...missing,
      ...quick,
      ...other,
    ];
  }

  /// 가기 전에 확인할 것 (누군가의 피할 것·못 먹는 음식과 부딪히는 곳, 오래 걷는 구간). 코스에 붙은 차례대로
  static List<CourseReason> cautionsOf(GroupCandidate candidate) => [
        for (final c in candidate.cautions)
          if (c.trim().isNotEmpty) _caution(c.trim()),
      ];

  /// 띠 아랫줄: 코스를 바꾼 이유를 먼저, 두 개까지 (예: '비 예보라 실내로 · 못 먹는 음식 피함')
  static String preview(List<CourseReason> reasons) {
    const order = [
      CourseReasonKind.weather,
      CourseReasonKind.notice,
      CourseReasonKind.swap,
      CourseReasonKind.missing,
      CourseReasonKind.far,
      CourseReasonKind.skipped,
      CourseReasonKind.repeat,
      CourseReasonKind.kept,
      CourseReasonKind.taste,
      CourseReasonKind.quickStop,
      CourseReasonKind.other,
    ];
    final picked = <String>[];
    // 의견을 합쳐 바꾼 곳이 있으면 그것부터 (2026-12-10 확정 화면 시안)
    for (final r in reasons) {
      if (r.title != opinionSwapTitle) continue;
      final word = r.brief ?? r.title;
      if (!picked.contains(word)) picked.add(word);
      if (picked.length == 2) return picked.join(' · ');
    }
    for (final kind in order) {
      for (final r in reasons) {
        if (r.kind != kind) continue;
        final word = r.brief ?? r.title;
        if (!picked.contains(word)) picked.add(word);
        if (picked.length == 2) return picked.join(' · ');
      }
    }
    return picked.join(' · ');
  }

  /// 장소 카드 배지: 장소 차례마다 (주의가 먼저, 같은 글은 한 번, 두 개까지)
  static List<List<StopBadgeSpec>> badgesFor(
    List<GroupStop> stops,
    List<CourseReason> reasons,
    List<CourseReason> cautions,
  ) =>
      badgesOf([for (final s in stops) (name: s.name, category: s.category)], reasons, cautions);

  /// [badgesFor]의 속: 모임·상황별 코스가 같이 쓴다. 칸은 [CourseApiService.slotOf]로 본다 (디저트 가게는 카페 칸)
  static List<List<StopBadgeSpec>> badgesOf(
    List<({String name, String category})> stops,
    List<CourseReason> reasons,
    List<CourseReason> cautions,
  ) {
    return [
      for (final stop in stops)
        () {
          final slot = CourseApiService.slotOf(stop.category);
          final out = <StopBadgeSpec>[];
          for (final r in [...cautions, ...reasons]) {
            final label = r.badge;
            if (label == null) continue;
            final here = r.place == stop.name || r.badgePlaces.contains(stop.name) || r.badgeSlots.contains(slot);
            if (!here || out.any((b) => b.label == label)) continue;
            out.add((label: label, warn: r.isCaution || r.badgeAccent));
          }
          return out.take(2).toList();
        }(),
    ];
  }

  /// 모두의 취향: 장소마다 취향 표시가 붙은 사람 수 (누구인지는 세지 않는다)
  static CourseReason _tasteReason(List<GroupStop> stops) {
    final parts = <String>[];
    for (final stop in stops) {
      final count = stop.tasteMarks.values.where((marks) => marks.isNotEmpty).length;
      if (count > 0 && !parts.any((p) => p.startsWith('${stop.category}${topic(stop.category)} '))) {
        parts.add('${stop.category}${topic(stop.category)} $count명');
      }
    }
    return CourseReason(
      kind: CourseReasonKind.taste,
      title: '모두의 취향',
      brief: '모두의 취향 반영',
      text: parts.isEmpty ? '모두의 설문 답을 섞어 짰어요' : '모두의 설문 답을 섞어 짰어요. ${parts.join(', ')}의 취향과 맞아요',
    );
  }

  /// 날씨 한 줄 ([CourseWeather.notice]): "비 예보(70%)가 있어서 활동은 실내로 골랐어요. …" 등
  static CourseReason? weatherReason(String line) {
    const at = '약속 시간에 ';
    final head = line.startsWith(at) ? line.substring(at.length) : line;
    final word = head.startsWith('비 예보')
        ? '비 예보'
        : head.startsWith('눈 예보')
            ? '눈 예보'
            : head.startsWith('미세먼지')
                ? '미세먼지'
                : head.startsWith('체감 ') && head.contains('추울')
                    ? '추위'
                    : head.startsWith('체감 ') && head.contains('더울')
                        ? '더위'
                        : null;
    if (word == null) return null;
    final String title;
    if (line.contains('활동은 실내로 골랐어요')) {
      title = switch (word) {
        '추위' => '추워서 실내로',
        '더위' => '더워서 실내로',
        _ => '$word라 실내로',
      };
    } else if (line.contains('실내 활동을 찾았는데')) {
      title = '$word · 실내 활동 없음';
    } else {
      title = switch (word) {
        '미세먼지' => '미세먼지 나쁨',
        '추위' => '많이 추움',
        '더위' => '많이 더움',
        _ => '$word 있음',
      };
    }
    return CourseReason(kind: CourseReasonKind.weather, title: title, text: line, weather: word);
  }

  static final RegExp _swapPlace = RegExp(r'대신 (.+?)(?:을\(를\)|을|를) 넣었어요');

  /// 고른 활동 대신 넣은 곳 ([GroupRecommendService.unmatchedActivityNotice])
  static CourseReason? _swapReason(String line) {
    if (!line.startsWith('고른 활동(')) return null;
    final place = _swapPlace.firstMatch(line)?.group(1);
    return CourseReason(
      kind: CourseReasonKind.swap,
      title: '고른 활동 대신 넣은 곳',
      brief: '대신 넣은 활동',
      text: line,
      badge: place == null ? null : '대신 넣은 곳',
      place: place,
    );
  }

  /// 의견을 합쳐 바꾼 칸 한 줄 (2026-12-10). 확정하면 처음 코스가 지워져서, 합칠 때 코스 안내(slotNote)에 남겨 둔다.
  static const String opinionSwapTitle = '의견으로 바꾼 곳';
  static const String opinionSwapBadge = '바뀜';
  static final RegExp _opinionSwap = RegExp(r'^의견으로 바꾼 곳: (\S+) (.+) → (.+)$');

  /// slotNote에 넣는 줄: '의견으로 바꾼 곳: 카페 북카페 하루 → 카페 온도'
  static String opinionSwapLine(String slot, String from, String to) => '$opinionSwapTitle: $slot $from → $to';

  static bool isOpinionSwapLine(String line) => _opinionSwap.hasMatch(line.trim());

  static CourseReason? opinionSwapReason(String line) {
    final m = _opinionSwap.firstMatch(line.trim());
    if (m == null) return null;
    final slot = m.group(1)!;
    final to = m.group(3)!.trim();
    return CourseReason(
      kind: CourseReasonKind.swap,
      title: opinionSwapTitle,
      brief: '의견 받아 $slot 바꿈',
      text: '$slot: ${m.group(2)!.trim()} → $to',
      badge: opinionSwapBadge,
      place: to,
    );
  }

  static final RegExp _missingNames = RegExp(r'갈 만한 (.+?)(?:이|가) 없어서 빼고 짰어요');
  static final RegExp _failedNames = RegExp(r'연결이 불안정해서 (.+?)(?:을|를) 찾지 못하고 짰어요');

  /// 빠진 칸 ([CourseApiService.missingSlotsNotice])
  static CourseReason? missingReason(String line) {
    if (_missingNames.firstMatch(line)?.group(1) case final names?) {
      // 밤늦게 닫아서 뺀 것은 짧은 말에도 이유를 (2026-12-10 "카페는 빼고"만 보여 '근처에 카페가 없다'로 읽혔다)
      final closed = line.contains('문을 닫아서');
      return CourseReason(
        kind: CourseReasonKind.missing,
        title: closed ? '밤늦게 닫아서 $names${topic(names)} 빼고' : '$names${topic(names)} 빼고',
        brief: closed ? '$names${topic(names)} 밤늦게 닫아서 빼고' : null,
        text: line,
      );
    }
    if (_failedNames.firstMatch(line)?.group(1) case final names?) {
      return CourseReason(kind: CourseReasonKind.missing, title: '$names 못 찾음', text: line);
    }
    return null;
  }

  static final RegExp _insteadOf = RegExp(r'(\S+ 대신 \S+?로) 짰어요');
  static final RegExp _without = RegExp(r'(\S+[은는] 빼고) 짰어요');

  /// 방장이 고른 구성과 달라진 이유 ([GroupRecommendService.replaceBarSlot]): '술집 대신 카페로' / '술집은 빼고'
  static String _noticeTitle(String notice) =>
      _insteadOf.firstMatch(notice)?.group(1) ?? _without.firstMatch(notice)?.group(1) ?? '코스 구성을 바꿈';

  /// 주의 한 줄 ([GroupRecommendService.cautionsFor], 오래 걷는 구간)
  static CourseReason _caution(String text) {
    final place = RegExp(r' · (.+?)(?:은\(는\) .*)?$').firstMatch(text)?.group(1)?.trim();
    if (text.contains('못 먹는 음식이 있는 친구가 있어요')) {
      return CourseReason(
        kind: CourseReasonKind.caution,
        title: '알레르기 확인',
        text: text,
        badge: '알레르기 확인',
        badgeSlots: eatingSlots,
      );
    }
    final (title, badge) = text.contains('못 먹는 친구가 있어요')
        ? ('메뉴 확인', '메뉴 확인')
        : text.startsWith('시끄러운 곳을')
            ? ('시끄러울 수 있어요', '시끄러울 수 있음')
            : text.startsWith('웨이팅을') || text.startsWith('붐비는 곳을')
                ? ('웨이팅이 길 수 있어요', '웨이팅 많음')
                : text.contains('오래 걸리는 구간')
                    ? ('오래 걷는 구간', null)
                    : ('확인해 주세요', '확인 필요');
    return CourseReason(
      kind: CourseReasonKind.caution,
      title: title,
      text: text,
      badge: place == null ? null : badge,
      place: place,
    );
  }

  /// 받침이 있으면 '은', 없으면 '는' (식사는, 활동은)
  static String topic(String word) {
    if (word.isEmpty) return '는';
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return '는';
    return (code - 0xAC00) % 28 == 0 ? '는' : '은';
  }
}
