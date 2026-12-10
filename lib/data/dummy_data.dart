import 'package:flutter/material.dart';
import '../models/models.dart';

/// 취향 선택 단계에서 사용하는 선택지 목록
class OptionSets {
  OptionSets._();

  /// '누구와' 칩에 보이는 말: 카카오맵 장소 화면 '함께 간 사람'과 같은 말 (2026-12-10). 저장 값은 그대로
  static String withWhomShown(String value) => const {
        '친구': '친구·지인',
        '연인': '연인·데이트',
        '회사 동료': '직장 모임',
        '아이와 함께': '어린이 동반',
        '반려동물과': '반려견 동반',
      }[value] ?? value;

  static const List<String> withWhom = [
    '연인', '가족', '친구',
    '회사 동료', '비즈니스 미팅', '혼자',
    '부모님', '아이와 함께', '소개팅',
    '반려동물과', '단체 모임', '기타',
  ];

  // 점심/저녁/브런치는 날짜·시간 단계의 시작 시간으로 판단한다.
  // 2026-12-03 설문 바꾸기 회의: 겹치지 않는 현실적인 목록으로. '누구와'에 있는 말(연인·데이트)은 빼고
  // 어떤 날인지만 묻는다 (연인 + 축하할 날 = 기념일, 친구 + 축하할 날 = 생일). 예전 값은 [SurveyValues.situation]으로 옮긴다.
  static const List<String> situations = [
    '평소처럼 편하게', '축하할 날', '오랜만의 만남',
    '신나게 놀기', '여유롭게 쉬기', '기타',
  ];

  /// 상황 칩 한 줄 설명. 고른 칩 아래에 보여 준다. 키는 [situations] 값 그대로.
  /// (2026-11-25 사용 테스트 S12: 비슷해 보이는 칩끼리 헷갈리지 않게)
  static const Map<String, String> situationDescriptions = {
    '평소처럼 편하게': '특별한 일 없이 편하게 만나는 날',
    '축하할 날': '생일·기념일·합격처럼 축하할 일이 있는 날',
    '오랜만의 만남': '오랜만에 만나 이야기를 많이 나누는 날',
    '신나게 놀기': '방탈출·볼링처럼 몸을 움직이며 노는 날',
    '여유롭게 쉬기': '산책하며 여유롭게 쉬는 날',
    '기타': '아래 칸에 어떤 상황인지 적어 주세요',
  };

  static const List<String> foodTypes = [
    '한식', '양식', '일식', '중식',
    '분식', '아시아', '샐러드',
    // 화면은 FoodPicker: 누른 순서가 1·2·3순위, 고른 갈래 아래 세부 종류(lib/data/food_catalog.dart), 칩 아래 직접 적는 칸
  ];

  // 2026-12-03 설문 바꾸기 3단계: '분위기'(moods) 선택지는 없앴다. 칸별 자리 조건은 PlaceConditions(lib/services/place_conditions.dart).

  /// 하고 싶은 활동의 대분류 11개 (2026-12-03 활동 세분화 A안). 하위 항목·검색어는 lib/data/activity_catalog.dart,
  /// 설문 칩은 ActivityPicker(대분류를 누르면 하위가 펼쳐진다). 공연은 예매가 따로 필요해서 뺐다 ('공연·영화' → '영화').
  static const List<String> activities = [
    '놀이', '운동', '만들기', '전시', '영화', '구경·쇼핑',
    '산책·명소', '책·음악', '동물', '이색 체험', '쉼',
  ];

  static const List<String> priorities = [
    '맛집', '분위기', '가성비', '프라이버시',
    '사진 명소', '특별한 경험', '접근성',
  ];

  /// 1인 예산. Google 가격 정보가 1만원 단위 구간(1~2만원, 2~3만원 …)이라 그 구간에 맞춘다.
  /// (예전에는 2~3만원이 없어서 그 사이 예산을 고를 수 없었다. 2026-11-24)
  /// 2026-12-03: '~1만원'은 뺐다 (예전에 고른 값은 '1~2만원'으로 옮긴다)
  static const List<String> budgets = [
    '1~2만원', '2~3만원', '3~5만원', '5만원~',
  ];

  /// 알레르기 · 못 먹는 음식
  static const List<String> dietaryRestrictions = [
    '갑각류', '견과류', '해산물', '회·날것',
    '유제품', '밀가루', '매운 음식', '고수',
  ];

  /// 고른 못 먹는 음식을 얼마나 피할지 (칩을 하나라도 고르면 묻는다, 2026-12-07 바뀐 설문 반영 확인 8절).
  /// 알레르기면 그 재료를 많이 쓰는 업종(분식·중식·디저트 등)까지 빼고, 아니면 지금처럼 주메뉴인 가게만 뺀다 (기본).
  static const String dietaryStrictLevel = '조금도 안 돼요(알레르기)';
  static const String dietaryMainOnlyLevel = '주메뉴만 피하면 돼요';
  static const List<String> dietaryLevels = [dietaryStrictLevel, dietaryMainOnlyLevel];

  /// 피하고 싶은 것 (설문 화면).
  /// 2026-12-03: 다른 질문과 겹치는 셋을 뺐다. 사람이 많은 곳 → 웨이팅과 합침, 걷는 거리가 먼 곳 → 첫 화면 걷는 시간,
  /// 너무 비싼 곳 → 예산. 예전에 고른 값은 [SurveyValues.avoidFactors]로 옮긴다.
  static const List<String> avoidFactors = [
    '웨이팅이 긴 곳',
    '시끄러운 곳',
    '술자리',
  ];

  /// 모임 한 줄 메모를 AI가 읽을 때 고를 수 있는 '피하고 싶은 것'.
  /// 설문에서는 뺐지만 메모의 "많이 걷기 싫어요"·"비싼 데 말고"는 그대로 알아듣는다 (엔진도 이 값들을 지킨다).
  static const List<String> memoAvoidFactors = [
    '웨이팅이 긴 곳',
    '걷는 거리가 먼 곳',
    '시끄러운 곳',
    '술자리',
    '너무 비싼 곳',
    '사람이 많은 곳',
  ];
}

/// 혼자(상황 기반) 흐름 - 기본 추천 코스
final RecommendedCourse soloPrimaryCourse = RecommendedCourse(
  headerTitle: '지금 상황에 딱 맞는\n코스를 준비했어요!',
  estimatedDuration: '4시간',
  stops: const [
    CourseStop(
      category: '식사',
      timeRange: '18:00 ~ 19:30',
      name: '생선구이소반',
      info: '한식 · 사직동 · 1km',
      icon: Icons.restaurant,
      color: Color(0xFFE8734A),
    ),
    CourseStop(
      category: '카페',
      timeRange: '19:40 ~ 21:00',
      name: '본지르트 베이커리 서촌',
      info: '카페 · 필운동 · 1km',
      icon: Icons.local_cafe,
      color: Color(0xFFC98B4A),
    ),
    CourseStop(
      category: '활동',
      timeRange: '21:00 ~ 22:00',
      name: '광화문광장',
      info: '광장 · 종로구 · 1.5km',
      icon: Icons.park,
      color: Color(0xFF4A7BC9),
    ),
  ],
  detailStopIndex: 0,
  detail: PlaceDetail(
    category: '한식 · 사직동',
    rating: 4.7,
    reviewCount: 373,
    description: '따뜻하고 편안한 분위기의 한식당이에요.\n정갈한 생선구이와 다양한 반찬을 부담 없이 즐길 수 있어요.',
    hours: '매일 11:00 ~ 20:30',
    menu: '고등어구이, 물회',
    priceRange: '1인 15,000원 ~ 20,000원',
    facility: '화장실',
    icon: Icons.restaurant,
    color: Color(0xFFE8734A),
  ),
);

/// 혼자(상황 기반) 흐름 - 다시 추천했을 때(아쉬우셨나요) 코스
final RecommendedCourse soloAltCourse = RecommendedCourse(
  headerTitle: '아쉬우셨나요?\n다른 코스를 준비했어요',
  estimatedDuration: '4시간',
  stops: const [
    CourseStop(
      category: '식사',
      timeRange: '18:00 ~ 19:30',
      name: '중앙해장 광화문점',
      info: '한식 · 종로구 · 2km',
      icon: Icons.restaurant,
      color: Color(0xFFE8734A),
    ),
    CourseStop(
      category: '카페',
      timeRange: '19:40 ~ 21:00',
      name: '개성스카페',
      info: '카페 · 종로구 · 0.5km',
      icon: Icons.local_cafe,
      color: Color(0xFFC98B4A),
    ),
    CourseStop(
      category: '활동',
      timeRange: '21:00 ~ 22:00',
      name: '청계천',
      info: '공원 · 종로구 · 1.7km',
      icon: Icons.park,
      color: Color(0xFF4A7BC9),
    ),
  ],
  detailStopIndex: 0,
  detail: PlaceDetail(
    category: '한식 · 종로구',
    rating: 4.5,
    reviewCount: 201,
    description: '깔끔하고 시원한 국물이 일품인 해장 전문점이에요.\n부담 없는 가격에 든든한 한끼를 즐길 수 있어요.',
    hours: '매일 09:00 ~ 22:00',
    menu: '해장국, 선지국',
    priceRange: '1인 9,000원 ~ 13,000원',
    facility: '화장실, 주차',
    icon: Icons.restaurant,
    color: Color(0xFFE8734A),
  ),
);

/// 친구들과 함께 흐름 - 기본 추천 코스
RecommendedCourse friendsPrimaryCourse(String namesLabel) => RecommendedCourse(
      headerTitle: '$namesLabel을(를) 위한\n맞춤 코스예요!',
      estimatedDuration: '5시간',
      stops: const [
        CourseStop(
          category: '식사',
          timeRange: '12:00 ~ 13:30',
          name: '광명한정식',
          info: '한식 · 광명시 · 3.5km',
          icon: Icons.restaurant,
          color: Color(0xFFE8734A),
        ),
        CourseStop(
          category: '카페',
          timeRange: '14:00 ~ 15:30',
          name: '힛더 스팟',
          info: '카페 · 가산동 · 4.5km',
          icon: Icons.local_cafe,
          color: Color(0xFFC98B4A),
        ),
        CourseStop(
          category: '활동',
          timeRange: '16:00 ~ 17:00',
          name: '시민공원',
          info: '공원 · 광명시 · 4.9km',
          icon: Icons.park,
          color: Color(0xFF4A7BC9),
        ),
      ],
      detailStopIndex: 1,
      detail: const PlaceDetail(
        category: '카페 · 가산동',
        rating: 4.5,
        reviewCount: 124,
        description: '따뜻하고 편안한 분위기의 감성카페예요.\n다양한 디저트와 커피를 부담 없이 즐길 수 있어요.',
        hours: '매일 10:00 ~ 22:00',
        menu: '소세지 빵, 슈크림 빵',
        priceRange: '1인 5,000원 ~ 10,000원',
        facility: '주차, 와이파이, 화장실',
        icon: Icons.local_cafe,
        color: Color(0xFFC98B4A),
      ),
    );

/// 친구들과 함께 흐름 - 다시 추천했을 때(아쉬우셨나요) 코스
RecommendedCourse friendsAltCourse(String namesLabel) => RecommendedCourse(
      headerTitle: '아쉬우셨나요?\n다른 분위기의 코스예요',
      estimatedDuration: '6시간',
      stops: const [
        CourseStop(
          category: '식사',
          timeRange: '12:00 ~ 13:30',
          name: '라라코스트',
          info: '양식 · 철산동 · 1.2km',
          icon: Icons.restaurant,
          color: Color(0xFFE8734A),
        ),
        CourseStop(
          category: '카페',
          timeRange: '14:00 ~ 15:30',
          name: '와일',
          info: '카페 · 철산동 · 1km',
          icon: Icons.local_cafe,
          color: Color(0xFFC98B4A),
        ),
        CourseStop(
          category: '활동',
          timeRange: '16:00 ~ 17:00',
          name: '더홀릭 보드게임카페',
          info: '게임 · 일산동 · 1.7km',
          icon: Icons.casino,
          color: Color(0xFF4A7BC9),
        ),
      ],
      detailStopIndex: 0,
      detail: const PlaceDetail(
        category: '양식 · 철산동',
        rating: 4.6,
        reviewCount: 88,
        description: '분위기 좋은 캐주얼 양식당이에요.\n든든한 파스타와 스테이크를 즐길 수 있어요.',
        hours: '매일 11:30 ~ 21:30',
        menu: '스테이크, 크림 파스타',
        priceRange: '1인 18,000원 ~ 25,000원',
        facility: '주차, 화장실',
        icon: Icons.restaurant,
        color: Color(0xFFE8734A),
      ),
    );
