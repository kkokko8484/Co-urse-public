/// 예약 권장 표시 (2026-12-07, docs/specs/reservation.md).
///
/// 가게가 우리 앱에 등록하지 않아도 알 수 있는 만큼만: 최근 1년 블로그 후기(미리보기)에
/// '예약 필수'·'예약하고 갔다'는 말이 얼마나 나오는지로 짐작한다. 같은 블로그 검색([BlogActivityService.activity])
/// 결과에서 세서 추가 조회는 없다. 예약은 네이버 지도·카카오맵에서 한다 ([MapLinks]).
///
/// 실측 (2026-12-07, 서울 15종 60곳, 최근 1년 이름이 들어간 글 중 예약 얘기):
/// - 방탈출 1~2 · 반지·도자기 공방 1~5 · 오마카세 0~8 · 파인다이닝 1~5 (미리보기만 봐서 적게 나온다)
/// - 볼링장·카페·고깃집·이자카야·클라이밍 0~1 · 와인바·보드게임카페·전시 0~3
/// → 예약제 업종(방탈출·공방·원데이클래스·오마카세)은 업종으로 정하고,
///   그 밖에는 예약 얘기 글이 3개 이상이면서 이름이 들어간 글의 1/12 이상이면 '예약 추천'.
///   '예약 필수'처럼 꼭 해야 한다는 글이 2개 이상(또는 1개 + 예약 얘기 3개 이상)이면 '예약 필수'.
/// - "예약 필요 여부" 같은 안내 틀 문구는 빼고, "예약 없이 갔다"·"예약 불가"는 예약 얘기로 세지 않는다.
library;

enum ReserveLevel {
  /// 가기 전에 꼭 예약
  must,

  /// 예약하고 가면 좋다 (붐비면 못 들어갈 수 있다)
  recommend,
}

/// 왜 그렇게 봤는지 (화면 설명에 쓴다)
enum ReserveReason {
  /// 예약제로 운영하는 업종 (방탈출·공방·원데이클래스·오마카세)
  category,

  /// 후기에 '예약 필수'라는 말이 여러 번
  mustPosts,

  /// 후기에 예약하고 갔다는 글이 많음
  posts,
}

/// 블로그 글 하나가 예약에 대해 하는 말
enum ReserveMention { none, soft, strong, negated }

class ReservationHint {
  final ReserveLevel level;
  final ReserveReason reason;

  const ReservationHint(this.level, this.reason);

  // ── 확인한 정보 한 줄([CourseStop.verified], 모임 GroupStop.verified)에 붙는 말 ──
  // 화면은 이 말을 찾아 [예약 필수]·[예약 추천] 표시로 바꿔 보여 준다 (회색 줄에서는 뺀다).

  static const String categoryLabel = '예약제 업종';
  static const String mustLabel = '예약 필수 후기';
  static const String postsLabel = '예약 후기 많음';
  static const List<String> labels = [categoryLabel, mustLabel, postsLabel];

  String get label => switch (reason) {
        ReserveReason.category => categoryLabel,
        ReserveReason.mustPosts => mustLabel,
        ReserveReason.posts => postsLabel,
      };

  bool get isMust => level == ReserveLevel.must;

  /// 카드에 붙는 짧은 표시
  String get chipText => isMust ? '예약 필수' : '예약 추천';

  /// 예약 안내 창 제목
  String get title => isMust ? '예약하고 가세요' : '예약하고 가면 좋아요';

  /// 왜 그렇게 봤는지 한 줄
  String get because => switch (reason) {
        ReserveReason.category => '방탈출·공방·원데이클래스·오마카세는 대부분 예약제로 운영해요.',
        ReserveReason.mustPosts => "최근 블로그 후기에 '예약 필수'라는 말이 여러 번 나와요.",
        ReserveReason.posts => '최근 블로그 후기에 예약하고 갔다는 글이 많아요. 붐비는 시간에는 자리가 없을 수 있어요.',
      };

  /// 저장할 때 쓰는 이름 ('must:mustPosts')과 그 반대
  String get code => '${level.name}:${reason.name}';

  static ReservationHint? fromCode(String? code) {
    final parts = (code ?? '').split(':');
    if (parts.length != 2) return null;
    final level = ReserveLevel.values.where((l) => l.name == parts[0]).firstOrNull;
    final reason = ReserveReason.values.where((r) => r.name == parts[1]).firstOrNull;
    return level == null || reason == null ? null : ReservationHint(level, reason);
  }

  /// 확인한 정보 한 줄에서 예약 표시를 찾는다 (없으면 null)
  static ReservationHint? ofVerified(String verified) {
    if (verified.isEmpty) return null;
    final parts = verified.split(' · ').map((p) => p.trim()).toSet();
    if (parts.contains(categoryLabel)) return const ReservationHint(ReserveLevel.must, ReserveReason.category);
    if (parts.contains(mustLabel)) return const ReservationHint(ReserveLevel.must, ReserveReason.mustPosts);
    if (parts.contains(postsLabel)) return const ReservationHint(ReserveLevel.recommend, ReserveReason.posts);
    return null;
  }

  /// 확인한 정보 한 줄에서 예약 표시를 뺀 것 (표시로 따로 보여 줄 때)
  static String withoutLabels(String verified) =>
      verified.split(' · ').where((p) => !labels.contains(p.trim())).join(' · ');

  /// 예약제로 운영하는 업종인지 (이름·카카오 업종으로)
  static bool categoryRequires(String name, String category) {
    final text = '$name $category';
    return text.contains('방탈출') ||
        text.contains('오마카세') ||
        name.contains('공방') ||
        name.contains('원데이') ||
        category.contains('공방') ||
        category.contains('도자기') ||
        category.contains('목공예');
  }

  // ── 글 하나 읽기 ──

  /// 안내 틀 문구 ("예약 필요 여부: X", "예약 여부") — 예약 얘기가 아니다
  static final RegExp _boilerplate = RegExp(r'예약\s*(필요\s*)?여부');

  /// 꼭 해야 한다는 말. "예약 필수는 아니에요"처럼 뒤집는 말이 붙으면 세지 않는다
  static final RegExp _strong = RegExp(
    r'예약\s*(은|이)?\s*필수(?!\s*(는|가)?\s*(아니|아님|아냐|X|x))'
    r'|예약제(?!\s*(가|는)?\s*아니)'
    r'|100\s*%\s*예약'
    r'|예약\s*없이는'
    r'|예약\s*(을\s*)?안\s*하면'
    r'|예약\s*오픈'
    r'|예약\s*경쟁'
    r'|예약이\s*꽉'
    r'|예약\s*마감'
    r'|꼭\s*예약'
    r'|예약\s*꼭',
  );

  /// 예약 없이 갔거나 예약을 안 받는다는 말
  static final RegExp _negated = RegExp(
    r'예약\s*(은|을|도)?\s*(없이|안\s*하고|안\s*해도|안\s*했|안하고|안해도|안했|불가|안\s*받|받지\s*않|X\b)'
    r'|예약\s*(이|은)?\s*필요\s*(없|X|x)'
    r'|노\s*예약|워크\s*인|현장\s*대기만',
  );

  /// 예약하고 갔다·할 수 있다·하라는 말
  static final RegExp _soft = RegExp(
    r'예약\s*했|예약을\s*했|예약하고|예약해서|예약\s*후|네이버\s*예약|캐치테이블\s*예약'
    r'|예약\s*가능|미리\s*예약|사전\s*예약|예약\s*(을\s*)?(추천|권장)|예약하시|예약하세요|예약하길'
    r'|예약\s*(이\s*)?필요',
  );

  /// 글 하나(제목+미리보기, 태그 없는 글)가 예약에 대해 하는 말
  static ReserveMention classify(String text) {
    final plain = text.replaceAll(_boilerplate, ' ');
    if (!plain.contains('예약') && !plain.contains('워크인')) return ReserveMention.none;
    if (_strong.hasMatch(plain)) return ReserveMention.strong;
    if (_negated.hasMatch(plain)) return ReserveMention.negated;
    if (_soft.hasMatch(plain)) return ReserveMention.soft;
    return ReserveMention.none;
  }

  /// 블로그로 센 것 → 예약 표시 (모르면·필요 없어 보이면 null)
  /// - [named]: 최근 1년 가게 이름이 들어간 글 수
  /// - [reserves]: 그중 예약 얘기(필수·추천·했다) 글 수, [musts]: 그중 꼭 해야 한다는 글 수
  /// - [negated]: 예약 없이 갔다·예약을 안 받는다는 글 수
  static ReservationHint? judge({
    required String name,
    required String category,
    required int named,
    required int reserves,
    required int musts,
    int negated = 0,
  }) {
    if (categoryRequires(name, category)) {
      return const ReservationHint(ReserveLevel.must, ReserveReason.category);
    }
    // 예약을 안 받는다·예약 없이 갔다는 글이 더 많으면 표시하지 않는다
    if (negated >= 2 && negated >= reserves) return null;
    if (musts >= 2 || (musts >= 1 && reserves >= 3)) {
      return const ReservationHint(ReserveLevel.must, ReserveReason.mustPosts);
    }
    if (reserves >= 3 && reserves * 12 >= named) {
      return const ReservationHint(ReserveLevel.recommend, ReserveReason.posts);
    }
    return null;
  }
}
