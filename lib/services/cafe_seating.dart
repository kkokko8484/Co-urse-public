import 'kakao_local_service.dart';
import 'place_conditions.dart';
import 'place_info_service.dart';

/// 앉을 자리 판단 (블로그 후기)
enum SeatVerdict { yes, no, unknown }

/// 카페 한 곳의 '앉을 자리' 판단: 결과, 근거 말, 있다·없다고 한 블로그 수
class SeatEvidence {
  const SeatEvidence(this.verdict, {this.quote = '', this.yesBlogs = 0, this.noBlogs = 0});

  const SeatEvidence.unknown() : this(SeatVerdict.unknown);

  final SeatVerdict verdict;
  final String quote;
  final int yesBlogs;
  final int noBlogs;
}

/// 카페 칸은 앉아서 시간을 보낼 수 있는 곳만 (2026-12-05 사용자 결정, docs/specs/course_rules.md '카페 앉을 자리').
///
/// 기기 확인에서 카페 칸에 한정선(과일 찹쌀떡)이 들어갔는데, 후기를 보니 본점도 "좌석 없이 포장 전용"이고
/// 백화점·쇼핑몰 매장은 "웨이팅 등록 후 포장 구매"뿐이었다. 카카오 업종은 앉는 디저트 카페와 똑같이
/// '테마카페 > 디저트카페'라 업종만으로는 가를 수 없어서, 칸별 자리 조건과 같은 방법(블로그 후기 표현)으로 본다.
/// - 이름이 테이크아웃·포장 전문이면 뺀다 ([takeoutByName]).
/// - "가게 이름 + 구 + 좌석" 블로그 글에서 '포장 전용·좌석 없음' 블로그가 있고, '좌석 있음' 블로그가 그 두 배를 넘지 않으면 뺀다.
///   (같은 글에 근처 다른 카페 얘기가 섞여 '좌석이 많다'가 잡히기도 해서 '없음'을 더 무겁게 본다.
///    사람이 많아 '앉을 자리가 없어서'는 세지 않는다)
/// - 디저트카페·간식 가게(떡·베이커리·도넛 등), 백화점·쇼핑몰 안 매장, 테이크아웃 위주 저가 커피 브랜드는
///   '좌석 있음' 후기가 있을 때만 넣는다 ([needsProof]). 나머지 카페는 대부분 앉을 자리가 있어 '없음' 후기가 없으면 넣는다.
/// 2026-12-05 블로그 실측 40곳: 한정선 3곳·김진환제과점·우마이당고·빽다방·컴포즈커피는 빠지고, 태극당·런던베이글뮤지엄·
/// 앤트러사이트·스타벅스 더현대·노티드·기댈빙·200도·학림다방 등은 남는다. 검색어에 '포장'을 더 붙이면 "이건 포장만 가능해요"
/// 같은 메뉴 얘기가 잡혀 앉는 빙수 가게까지 빠져서 '좌석' 한 번만 찾는다.
class CafeSeating {
  CafeSeating._();

  /// 블로그 검색에 붙이는 말
  static const String queryWord = '좌석';

  /// 캐시 key에 붙이는 이름
  static const String label = '앉을 자리';

  static final _takeoutName = RegExp(r'테이크\s?아웃|take\s?-?out|포장\s?전문|포장\s?전용', caseSensitive: false);

  /// 이름만 봐도 앉을 곳이 없는 곳 (테이크아웃·포장 전문)
  static bool takeoutByName(String name) => _takeoutName.hasMatch(name);

  /// 백화점·쇼핑몰 안 매장 (이름의 지점 이름으로 본다: '○○ 더현대서울점', '○○ 잠실롯데월드몰점')
  static final _mall = RegExp(
      r'백화점|더현대|아이파크몰|롯데월드몰|스타필드|타임스퀘어|아울렛|면세점|IFC\s?몰|코엑스몰|현대시티몰|엔터식스|AK\s?플라자|갤러리아|몰점|몰\s?\d+층',
      caseSensitive: false);

  static bool inMall(KakaoPlace place) => _mall.hasMatch(place.name);

  static List<String> _segments(KakaoPlace place) => place.categoryName.split('>').map((s) => s.trim()).toList();

  /// 간식 가게 (카카오 '음식점 > 간식 > 떡,한과 / 제과,베이커리 / 도넛 / 아이스크림' 등): 포장 위주인 곳이 많다
  static bool snackShop(KakaoPlace place) => _segments(place).contains('간식');

  /// 디저트카페 (카카오 '음식점 > 카페 > 테마카페 > 디저트카페'): 찹쌀떡·소금빵처럼 포장만 하는 가게도 이 업종이다
  static bool dessertCafe(KakaoPlace place) => _segments(place).contains('디저트카페');

  /// 테이크아웃 위주 저가 커피·음료 브랜드 (매장마다 자리가 몇 개뿐이거나 없다)
  static const List<String> takeoutBrands = [
    '메가MGC커피', '메가커피', '컴포즈커피', '빽다방', '더벤티', '매머드익스프레스', '매머드커피', '커피에반하다',
    '하삼동커피', '바나프레소', '만랩커피', '감성커피', '쥬씨', '공차',
  ];

  static bool takeoutBrand(KakaoPlace place) {
    final text = '${place.name} ${place.categoryName}'.replaceAll(' ', '');
    return takeoutBrands.any(text.contains);
  }

  /// '좌석 있음' 후기가 있어야 카페 칸에 넣는 곳
  static bool needsProof(KakaoPlace place) =>
      inMall(place) || snackShop(place) || dessertCafe(place) || takeoutBrand(place);

  // 좌석 앞에 오는 '어떤 좌석' 말: "콘센트 좌석은 없고", "2층 좌석은 없어요"는 그 자리만 없다는 말이라 세지 않는다
  static const String _seatKind =
      r'(?<!(콘센트|창가|단체|야외|테라스|루프탑|층|바|룸|소파|좌식|입식|\d인|커플|어린이|유아|흡연|대형|큰|넓은|편한|편안한|푹신한|예약|지정|전용|빈|남는|남은|여유|여분의)\s?)';

  // '포장 전용 줄·대기·키오스크'처럼 앉는 가게에도 있는 포장 창구 말은 세지 않는다
  static const String _notCounter =
      r'(?!\s*(줄|대기|웨이팅|라인|창구|카운터|키오스크|주문|메뉴|박스|용기|상자|봉투|케이스|패키지|입구|출입구|구역|코너|매대|쇼케이스|컵|백|쇼핑백))';

  /// 앉을 곳이 없다는 말 (가게 설명으로 쓰는 말만: '좌석 없이 포장 전용', '좌석은 없고', '홀 좌석 없음', '포장 전문').
  /// 사람이 많아서 '앉을 자리가 없어서·없었다', '빈 좌석 없이', '외부음식 취식 불가'는 세지 않는다.
  static final _no = RegExp(
      '포장\\s*(전용|전문)$_notCounter'
      '|테이크\\s*아웃\\s*(전용|전문)$_notCounter'
      r'|(테이크\s*아웃|포장)\s*만\s*(가능|돼|됨|되|됩|운영|할\s*수\s*있)'
      r'|(매장|내부|실내|홀|가게)\s*(내\s*|안\s*|에서\s*)?(취식|시식)\s*(은|이)?\s*(불가|안\s*(돼|됨|되|됩))'
      r'|(취식|시식)\s*(공간|자리|좌석)\s*(은|이)?\s*(따로\s*|별도로?\s*)?없'
      r'|(홀|매장|내부)\s*(내\s*)?좌석\s*(은|이)?\s*(따로\s*|아예\s*|전혀\s*|별도로?\s*)?(없(음|고|는|으며|습|어요|이|다)|x|×)'
      '|$_seatKind좌석\\s*은\\s*(따로\\s*|아예\\s*|전혀\\s*|별도로?\\s*)?없'
      '|$_seatKind좌석\\s*(이|도)?\\s*(따로|아예|전혀|별도로?)\\s*없'
      '|$_seatKind좌석\\s*없(음|이|는)'
      r'|좌석\s*[:：]\s*(없|x|×|❌)'
      r'|좌석\s*無'
      r'|(앉을|앉아서\s*먹을|먹고\s*갈)\s*(수\s*있는\s*)?(자리|곳|공간|좌석|테이블)\s*(은|는)\s*(따로\s*|아예\s*|전혀\s*|별도로?\s*)?없'
      r'|(앉을|앉아서\s*먹을|먹고\s*갈)\s*(수\s*있는\s*)?(자리|곳|공간|좌석|테이블)\s*(이|가|도)?\s*(따로|아예|전혀|별도로?)\s*없'
      r'|먹고\s*갈\s*수\s*있는\s*(자리|곳|공간|좌석|테이블)\s*(이|가)?\s*없(고|는|음|습|으며|다|어요)'
      r'|먹고\s*갈\s*수\s*(는\s*)?없'
      r'|매장\s*형태\s*[:：]?\s*포장'
      r'|스탠딩\s*(만\s*(가능|있)|only)'
      r'|스탠딩\s*전용\s*(매장|카페|가게)',
      caseSensitive: false);

  /// 앉을 곳이 있다는 말 ('1·2층 좌석', '바 테이블 좌석', '좌석이 넉넉', '좌석수 23석', '4인석', '다섯 테이블', '먹고 갈 수 있는').
  /// '주차 자리가 많다', '벤치에 앉아서 먹었다'(포장해서 밖에서 먹은 것), '차 안에서 먹었다'는 세지 않는다.
  static final _yes = RegExp(
      r'(?<!(주차장?|웨이팅|대기)\s?)(좌석|자리)\s*(이|도|은|가)?\s*((꽤|정말|진짜|생각보다|제법|엄청|넉넉하게|넉넉히|충분히|많이|넓게|다양하게|훨씬|은근|나름|더|잘|편하게)\s*){0,2}(많|넉넉|넓|마련|충분|여유|다양|널널|편안|편해|편하|푹신|아늑|배치|구비)'
      r'|(\d\s*층|내부|매장|실내|안쪽|홀|위층|윗층|야외|테라스|루프탑|창가|소파|단체|좌식|바)\s*(에\s*|에도\s*|에는\s*)?(테이블\s*)?좌석'
      r'|좌석\s*(공간|수\s*(가|도)?\s*(많|넉넉))'
      r'|좌석\s*수\s*[:：]?\s*(약\s*)?\d+'
      r'|좌석\s*(은|이)?\s*(바\s*테이블|테이블|소파|다인석|\d\s*인석)'
      r'|좌석\s*[:：]\s*(바|테이블|소파|약|\d|넉넉|많|있|다인|단체|실내|야외|테라스|창가|o|○|⭕)'
      r'|좌석\s*有'
      r'|좌석\s*(이|도)\s*((꽤|많이|넉넉히|따로)\s*)?있(어|고|습|는|으니|으며|음|다)'
      r'|\d+\s*(~\s*\d+\s*)?석(?!\s*\d*\s*조)(?=\s|[,.)/!~]|$|이|의|을|가|으로|정도|규모|이상|까지|쯤)'
      r'|\d\s*인\s*(석|테이블)|다인석|단체석'
      r'|(\d+|한|두|세|네|다섯|여섯|일곱|여덟|아홉|열)\s*(~\s*\d+\s*)?(개\s*)?테이블'
      r'|테이블\s*\d+\s*(~\s*\d+\s*)?개'
      r'|먹고\s*갈\s*수\s*있'
      r'|(매장|내부|실내|가게|홀|\d\s*층)\s*(에서|에서도|안에서)\s*(먹|마시|취식|시식)'
      r'|(?<!(벤치|계단|공원|파크|밖|바깥|차|길|한강|돗자리|잔디|집|호텔|숙소)\s?(에|에서|에서도)?\s?)앉아서\s*(먹고\s*갈|먹을\s*수\s*있|먹기\s*좋|마시|쉬|커피|이야기|수다|작업|대화|공부|책)'
      r'|테이블\s*(이|도)?\s*((꽤|많이|넉넉히)\s*)?(많|넉넉|여러)'
      r'|(매장|홀)\s*(내)?\s*취식\s*(이|도)?\s*(가능|ok)',
      caseSensitive: false);

  /// 블로그 글로 판단 (순수 함수). 근거로 쓰는 글은 칸별 자리 조건과 같다 ([PlaceConditions.usablePosts]:
  /// 제목에 가게 이름이 있고 모음·일기 글이 아니고, 지점 이름이 있으면 그 동네 글).
  /// 글마다 '없음'을 먼저 보고, 아니면 '있음'을 본다. 같은 블로그는 한 번만 센다.
  /// 없다는 블로그가 있고 있다는 블로그가 그 두 배를 넘지 않으면 no, 있다는 블로그만 있거나 훨씬 많으면 yes, 둘 다 없으면 unknown.
  static SeatEvidence judge(List<ConditionPost> posts, {required String core, List<String> area = const []}) {
    final yes = <String>{};
    final no = <String>{};
    String? yesQuote;
    String? noQuote;
    for (final post in PlaceConditions.usablePosts(posts, core: core, area: area)) {
      final text = '${post.title} / ${post.body}';
      final n = _no.firstMatch(text);
      if (n != null) {
        no.add(post.blog);
        noQuote ??= PlaceConditions.quoteAround(text, n);
        continue;
      }
      final y = _yes.firstMatch(text);
      if (y != null) {
        yes.add(post.blog);
        yesQuote ??= PlaceConditions.quoteAround(text, y);
      }
    }
    if (no.isNotEmpty && no.length * 2 >= yes.length) {
      return SeatEvidence(SeatVerdict.no, quote: noQuote ?? '', yesBlogs: yes.length, noBlogs: no.length);
    }
    if (yes.isNotEmpty) {
      return SeatEvidence(SeatVerdict.yes, quote: yesQuote ?? '', yesBlogs: yes.length, noBlogs: no.length);
    }
    return const SeatEvidence.unknown();
  }

  /// 가게 하나의 판단. 이름 핵심·동네 말은 칸별 자리 조건과 같게 정한다.
  /// '얼스어스 연남'·'런던베이글뮤지엄 안국'처럼 지점 이름이 '점' 없이 붙은 가게는 이름 핵심이 '얼스어스연남'이 되어
  /// "연남동 카페 얼스어스" 같은 글을 못 쓴다. 그렇게 쓸 글이 3개보다 적으면 끝 낱말을 동네 말로 보고
  /// 앞부분('얼스어스')을 이름으로 다시 센다 (글에 그 동네 말이 있어야 쓰고, 다른 지점 글은 뺀다). 더 많이 쓰는 쪽으로 판단한다.
  static SeatEvidence judgePlace(KakaoPlace place, List<ConditionPost> posts) {
    final core = PlaceInfoService.coreName(place.name);
    final area = PlaceConditions.areaWordsFor(place);
    final full = PlaceConditions.usablePosts(posts, core: core, area: area).length;
    final short = full < 3 ? shortNames(place) : null;
    if (short != null && PlaceConditions.usablePosts(posts, core: short.core, area: short.area).length > full) {
      return judge(posts, core: short.core, area: short.area);
    }
    return judge(posts, core: core, area: area);
  }

  /// '○○ 동네' 이름의 앞부분과 끝 낱말 (끝이 '○○점'이거나 앞부분이 너무 짧으면 null)
  static ({String core, List<String> area})? shortNames(KakaoPlace place) {
    final tokens = place.name.trim().split(RegExp(r'\s+'));
    if (tokens.length < 2 || tokens.last.endsWith('점')) return null;
    final core = PlaceInfoService.normalizeName(tokens.take(tokens.length - 1).join());
    final last = PlaceInfoService.normalizeName(tokens.last);
    if (core.length < 3 || last.length < 2) return null;
    return (core: core, area: [last]);
  }

  /// 카페 칸에 넣어도 되는지
  static bool allowed(KakaoPlace place, SeatEvidence seat) {
    if (takeoutByName(place.name) || seat.verdict == SeatVerdict.no) return false;
    return !needsProof(place) || seat.verdict == SeatVerdict.yes;
  }

  /// 뺀 까닭 (기록용)
  static String reasonFor(KakaoPlace place, SeatEvidence seat) {
    if (takeoutByName(place.name)) return '테이크아웃·포장 전문 (이름)';
    if (seat.verdict == SeatVerdict.no) return '앉을 자리 없다는 후기 "${seat.quote}"';
    final kind = inMall(place)
        ? '백화점·쇼핑몰 안 매장'
        : takeoutBrand(place)
            ? '테이크아웃 위주 브랜드'
            : snackShop(place)
                ? '간식 가게'
                : '디저트카페';
    return '$kind인데 앉을 자리 있다는 후기가 없음';
  }
}
