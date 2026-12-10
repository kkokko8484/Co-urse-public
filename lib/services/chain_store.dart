import 'package:flutter/foundation.dart';

import 'kakao_local_service.dart';

/// 체인(프랜차이즈) 가게인지 가늠한다 (2026-11-26, 2026-12-02 매장 수 기준).
/// 코스의 식사·카페·술집 칸에서는 체인을 추천하지 않는다 (사용 테스트에서 모임 후보에 '본죽&비빔밥cafe'가 나왔다).
/// 홈 '검증된 동네 맛집'과 같은 기준 (analysis/verified_places/scripts/build_verified.mjs):
/// 1. 잘 알려진 큰 프랜차이즈 이름으로 시작하면 체인
/// 2. 카카오 업종의 끝 단계가 보통 업종 이름이 아니라 브랜드 이름이고 가게 이름에 그 브랜드가 들어 있으면 그 브랜드,
///    이름에 '직영점'이 있으면 그 앞 이름이 브랜드다. 이 브랜드는 전국 매장이 [minChainStores]곳 이상일 때만 체인이다.
///    카카오는 프랜차이즈 가게의 업종 끝에 브랜드를 붙인다 (예: '음식점 > 한식 > 죽 > 본죽&비빔밥cafe').
///    2026-12-02: 노티드(28곳)·김영모과자점(7곳)·소호정(15곳)처럼 매장이 몇 곳뿐인 브랜드는 일부러 찾아가는 곳이라 빼지 않는다.
/// 매장 수는 미리 잰 표([_measured], analysis/verified_places/brand_store_counts.json)에서 찾고, 표에 없는 브랜드는
/// [prepare]가 카카오로 세어 앱을 끌 때까지 기억한다. 아직 모르면 체인으로 본다 (예전처럼).
/// 완벽하지는 않다: 카카오가 브랜드로 묶지 않았고 목록에도 없는 작은 프랜차이즈는 남을 수 있다.
class ChainStore {
  ChainStore._();

  /// 전국 매장이 이만큼 이상인 브랜드만 체인으로 본다
  static const int minChainStores = 30;

  static bool isChain(String name, String categoryName) {
    final brand = brandOf(name, categoryName);
    if (brand == null) return false;
    if (brand.known) return true;
    final count = storeCount(brand.name);
    // 모르거나(null) 세지 못했으면(0 이하: 이름이 달라 한 곳도 못 찾음) 예전처럼 체인으로 본다
    return count == null || count <= 0 || count >= minChainStores;
  }

  /// 가게의 브랜드와, 잘 알려진 큰 프랜차이즈인지. 브랜드가 안 보이면 null.
  static ({String name, bool known})? brandOf(String name, String categoryName) {
    final squashedName = _squash(name);
    if (squashedName.isEmpty) return null;

    final first = name.trim().split(RegExp(r'\s+')).first;
    for (final known in _known) {
      if (!squashedName.startsWith(_squash(known))) continue;
      // 두 글자 브랜드(본죽)는 이름 첫 낱말이 그 브랜드뿐이거나 뒤에 한글이 아닌 글자가 붙을 때만 ('본죽&비빔밥cafe')
      if (known.length >= 3 || first == known) return (name: known, known: true);
      if (first.length > known.length && !_hangul.hasMatch(first[known.length])) return (name: known, known: true);
    }

    final leaf = categoryName.split('>').last.trim();
    final brand = _squash(leaf);
    if (brand.length >= 2 && !_generic.contains(leaf) && squashedName.contains(brand)) {
      return (name: leaf, known: false);
    }

    if (name.contains('직영점')) {
      final words = name.trim().split(RegExp(r'\s+'));
      final head = words.length > 1 ? words.sublist(0, words.length - 1).join(' ') : name.replaceAll('직영점', '').trim();
      if (_squash(head).length >= 2) return (name: head, known: false);
    }
    return null;
  }

  /// 브랜드의 전국 매장 수 (모르면 null, 세어 봤는데 한 곳도 못 찾았으면 0)
  static int? storeCount(String brand) => _counts[_squash(brand)];

  /// 브랜드 매장 수를 기억해 둔다
  @visibleForTesting
  static void remember(String brand, int count) => _counts[_squash(brand)] = count;

  static final Map<String, int> _counts = Map.of(_measured);
  static final Map<String, Future<void>> _counting = {};
  static final KakaoLocalService _kakao = KakaoLocalService();

  /// 매장 수를 아직 모르는 브랜드를 카카오로 센다. 같은 브랜드는 한 번만, 실패하면 모르는 채로 둔다(= 체인).
  /// 코스가 체인을 가르기 전에 부른다. [count]는 테스트용.
  static Future<void> prepare(
    Iterable<KakaoPlace> places, {
    Future<int> Function(String brand, String categoryGroupCode)? count,
  }) async {
    final counter = count ??
        (String brand, String group) => _kakao.countStoresNamed(brand, categoryGroupCode: group, pages: 2);
    final waits = <Future<void>>[];
    for (final p in places) {
      final brand = brandOf(p.name, p.categoryName);
      if (brand == null || brand.known) continue;
      final key = _squash(brand.name);
      if (_counts.containsKey(key)) continue;
      final group = p.categoryGroupCode == 'CE7' ? 'CE7' : 'FD6';
      waits.add(_counting[key] ??= _countOnce(key, brand.name, group, counter));
    }
    if (waits.isEmpty) return;
    await Future.wait(waits).timeout(const Duration(seconds: 6), onTimeout: () => const <void>[]);
  }

  static Future<void> _countOnce(
    String key,
    String brand,
    String group,
    Future<int> Function(String brand, String categoryGroupCode) counter,
  ) async {
    try {
      _counts[key] = await counter(brand, group);
    } catch (e) {
      debugPrint('체인 매장 수 세기 실패: $brand $e');
    } finally {
      _counting.remove(key);
    }
  }

  static String _squash(String s) => s.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  static final _hangul = RegExp(r'[가-힣]');

  /// 카카오 업종 끝 단계 중 브랜드가 아닌 보통 이름 (이 밖의 끝 단계는 브랜드로 본다)
  static const _generic = <String>{
    '음식점', '한식', '중식', '일식', '양식', '분식', '카페', '간식', '술집', '뷔페', '패스트푸드', '치킨', '아시아음식',
    '퓨전요리', '패밀리레스토랑', '샤브샤브', '도시락',
    '육류,고기', '고기', '갈비', '삼겹살', '곱창,막창', '곱창', '막창', '대창', '소고기구이', '돼지고기구이', '양꼬치', '양갈비',
    '닭요리', '닭강정', '닭발', '오리', '족발,보쌈', '족발', '보쌈', '닭갈비', '찜닭', '불고기', '떡갈비', '육회',
    '국수', '칼국수', '냉면', '막국수', '국밥', '설렁탕', '곰탕', '해장국', '감자탕', '순대', '찌개,전골', '수제비', '죽',
    '삼계탕', '추어', '순두부', '두부', '두부전문점', '돼지국밥', '순대국', '콩나물국밥',
    '해물,생선', '회', '생선회', '횟집', '조개', '게,대게', '장어', '아구', '복어', '매운탕', '생선구이', '굴,전복', '낙지',
    '쭈꾸미', '해물찜', '아귀찜',
    '한정식', '쌈밥', '비빔밥', '백반,가정식', '기사식당', '주먹밥', '김밥', '떡볶이', '만두', '라면', '수육', '보리밥', '쌈',
    '국,탕', '전,빈대떡',
    '중국요리', '마라탕', '딤섬', '훠궈', '퓨전중식', '퓨전한식',
    '일식집', '초밥,롤', '돈까스,우동', '일본식라면', '이자카야', '철판요리', '카레', '오뎅,꼬치', '덮밥', '우동', '돈까스',
    '라멘', '규동', '오마카세', '스시',
    '이탈리안', '피자', '스테이크,립', '햄버거', '샌드위치', '멕시칸,브라질', '프랑스음식', '스페인음식', '브런치', '파스타',
    '베트남음식', '태국음식', '인도음식', '터키음식', '중동음식', '동남아음식', '쌀국수',
    '호프,요리주점', '실내포차', '실내포장마차', '포장마차', '와인바', '칵테일바', '일본식주점', '오뎅바', '전통주점', '막걸리',
    '커피전문점', '제과,베이커리', '베이커리', '디저트카페', '테마카페', '북카페', '갤러리카페', '키즈카페', '애견카페',
    '고양이카페', '만화카페', '전통찻집', '다방', '차', '무인카페', '스터디카페', '보드카페', '사주카페', '과일,주스전문점',
    '베이글', '케이크전문', '떡카페',
    '아이스크림', '떡,한과', '도넛', '와플', '초콜릿', '빙수', '토스트', '핫도그',
    '한식뷔페', '해산물뷔페', '푸드코트', '샐러드', '불고기,두루치기', '식품판매', '식품가공,제조', '주차장',
  };

  /// 잘 알려진 큰 프랜차이즈 이름 (전국 30곳 이상). 매장 수를 세지 않고 체인으로 본다.
  /// 2026-12-02: 재 보니 30곳이 안 되는 하이디라오·강강술래·송추가마골·신선설농탕·파리크라상·자연별곡·계절밥상·
  /// 로운샤브샤브·모던샤브하우스·치폴레·TGI는 뺐다 (카카오 브랜드면 매장 수로 다시 가린다).
  static const _known = <String>[
    '스타벅스', '투썸플레이스', '이디야', '메가커피', '메가MGC', '컴포즈커피', '빽다방', '파스쿠찌', '할리스', '엔제리너스',
    '커피빈', '폴바셋', '탐앤탐스', '드롭탑', '테라로사', '더벤티', '매머드커피', '커피에반하다', '공차', '설빙', '배스킨라빈스', '던킨',
    '크리스피크림', '파리바게뜨', '뚜레쥬르',
    '맥도날드', '버거킹', '롯데리아', 'KFC', '맘스터치', '노브랜드버거', '프랭크버거', '서브웨이', '도미노피자', '피자헛',
    '미스터피자', '아웃백', 'VIPS', '빕스', '애슐리', '매드포갈릭', '쿠우쿠우',
    '바르미', '소담촌', '채선당', '샤브올데이', '등촌샤브', '샤브20', '샤브향',
    '바른치킨', '교촌치킨', 'BBQ', 'BHC', '굽네치킨', '처갓집', '네네치킨', '깐부치킨', '60계치킨',
    '본죽', '본도시락', '김가네', '바르다김선생', '고봉민김밥', '김밥천국', '신전떡볶이', '엽기떡볶이', '두끼', '이삭토스트',
    '한촌설렁탕', '명륜진사갈비', '원할머니', '놀부', '새마을식당', '백채김치찌개', '홍콩반점',
    '역전우동', '한솥', '투파인드피터', '짬뽕지존',
    '역전할머니맥주', '생활맥주', '봉구비어', '한신포차',
  ];

  /// 미리 잰 브랜드 매장 수 (2026-12-02, 카카오 음식점·카페에서 이름이 브랜드로 시작하는 곳, 45는 '45곳 이상').
  /// analysis/verified_places/scripts/brand_counts.mjs → brand_store_counts.json. 키는 띄어쓰기를 빼고 소문자.
  static const Map<String, int> _measured = {
    '60계치킨': 45, '강강술래': 12, '경복궁': 15, '계절밥상': 6, '고메스퀘어': 42, '고봉민김밥': 45, '고피자': 44, '공차': 45, '과일에반하다프루타': 45,
    '교촌치킨': 45, '굽네치킨': 45, '금화왕돈까스': 45, '김가네': 45, '김밥천국': 45, '김영모과자점': 6, '깐부치킨': 45, '네네치킨': 45, '노랑통닭': 45,
    '노브랜드버거': 45, '노티드': 28, '놀부': 37, '달빛에구운고등어': 45, '대박곱창': 21, '더노벰버라운지': 24, '더벤티': 45, '더카페': 45, '던킨': 45,
    '도미노피자': 45, '두끼': 45, '둘둘치킨': 45, '드롭탑': 45, '등촌샤브': 45, '등촌샤브칼국수': 45, '뚜레쥬르': 45, '락희안': 5, '로운샤브샤브': 15,
    '롯데리아': 45, '마루샤브': 6, '마루샤브스카이': 1, '맘스터치': 45, '매드포갈릭': 39, '맥도날드': 45, '메가mgc': 45, '명륜진사갈비': 45,
    '명인갈비': 13, '모던샤브하우스': 6, '목동만복순대국': 7, '미스터피자': 45, '바르다김선생': 45, '바르미': 40, '바른치킨': 45, '방배김밥': 31,
    '배스킨라빈스': 45, '백억커피': 45, '백채김치찌개': 45, '버거킹': 45, '보난자커피': 30, '보드람치킨': 45, '보배반점': 45, '본도시락': 45, '본죽': 45,
    '봄담아': 32, '봉구비어': 45, '불로만치킨바베큐': 45, '브런치빈': 45, '빕스': 39, '빽다방': 45, '사과당': 45, '삼형제김밥': 44, '삿뽀로': 40,
    '새마을식당': 44, '생활맥주': 45, '샤브20': 45, '샤브연리지': 43, '샤브올데이': 45, '샤브토랑': 20, '샤브향': 45, '서가앤쿡': 36, '서오릉피자': 45,
    '서울호떡': 19, '설빙': 45, '소담촌': 45, '소호정': 15, '송추가마골': 22, '수유리우동집': 45, '스시이안앤': 44, '스타벅스': 45, '식물원김밥': 24,
    '신선설농탕': 29, '신전떡볶이': 45, '썬더치킨': 45, '아웃백': 45, '애슐리': 45, '양은이네': 45, '엉터리생고기무한대패': 45, '에이바우트커피': 42,
    '엔제리너스': 45, '역전우동': 45, '역전할머니맥주': 45, '오늘통닭': 45, '오발탄': 16, '옥소반': 20, '온정돈까스': 20, '올웨이즈샤브': 4,
    '용암돌솥해물누룽지탕': 5, '원조양평신내서울해장국': 3, '원할머니': 45, '원할머니보쌈족발': 41, '응큼떡볶이': 30, '이디야': 45, '이삭토스트': 45, '이촌동면옥': 3,
    '일일미미': 3, '자연별곡': 4, '잠수교집': 11, '쟝블랑제리': 5, '전민규의황제누룽지탕': 2, '쥬씨': 45, '짬뽕지존': 45, '참조은순대국전문점': 1, '채선당': 39,
    '채선당자연한가득': 30, '처갓집': 41, '청와옥': 9, '최가네샤브버섯칼국수': 1, '치폴레': 3, '커피니': 45, '커피빈': 45, '커피사피엔스': 45, '커피에반하다': 45,
    '컴포즈커피': 45, '코지하우스': 45, '콩두주백': 19, '쿠우쿠우': 45, '크리스피크림': 45, '탐앤탐스': 45, '테라로사': 36, '투썸플레이스': 45,
    '투파인드피터': 30, '파리바게뜨': 44, '파리크라상': 25, '파스쿠찌': 45, '편편집': 38, '폴바셋': 45, '프랭크버거': 45, '피자알볼로': 44, '피자헛': 45,
    '하이디라오': 14, '한솥': 45, '한스': 39, '한신포차': 44, '한촌설렁탕': 45, '할리스': 45, '해논미역': 7, '호코': 7, '홍루이젠': 45, '홍익돈까스': 45,
    '홍콩반점': 45, '후라이드참잘하는집': 45, 'bbq': 41, 'bhc': 45, 'kfc': 45,
  };
}
