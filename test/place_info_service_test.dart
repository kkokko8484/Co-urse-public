import 'package:course_app/models/models.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/place_info_service.dart';
import 'package:flutter_test/flutter_test.dart';

GooglePlace _place({double? rating, int count = 0}) => GooglePlace(
      id: 'g1',
      name: '테스트',
      address: '',
      lat: 0,
      lng: 0,
      rating: rating,
      userRatingCount: count,
      primaryType: '',
      googleMapsUri: '',
      photoNames: const [],
    );

void main() {
  group('같은 가게 이름 판단', () {
    test('지점명이 달라도 브랜드가 같으면 같은 가게', () {
      expect(PlaceInfoService.isSameName('스타벅스 하안사거리점', '스타벅스 광명하안점'), isTrue);
      expect(PlaceInfoService.isSameName('매머드커피 하안사거리점', '메머드커피(MMTH) 독산역점'), isTrue);
      expect(PlaceInfoService.isSameName('피자몰 뉴코아 광명점', '피자몰 뉴코아아울렛 광명'), isTrue);
    });

    test('Google 이름이 더 짧아도 같은 장소', () {
      expect(PlaceInfoService.isSameName('철망산근린공원', '철망산공원'), isTrue);
      expect(PlaceInfoService.isSameName('블루보틀 카페', '카페'), isFalse);
    });

    test('근처 다른 가게는 같은 가게로 보지 않음', () {
      expect(PlaceInfoService.isSameName('매머드커피 하안사거리점', '해머스미스커피광명하안점'), isFalse);
      expect(PlaceInfoService.isSameName('라면점빵', '김밥천국 광명점'), isFalse);
    });
  });

  group('같은 장소 판단 (거리 포함, 실측값)', () {
    bool same(String kakao, String google, double m, [String type = '']) =>
        PlaceInfoService.isSamePlace(kakao, google, meters: m, googleType: type);

    test('넓은 곳은 카카오와 Google 점이 멀어도 같은 장소', () {
      expect(same('장충단공원', '장충단공원', 119, 'park'), isTrue);
      expect(same('경복궁', '경복궁', 223, 'cultural_landmark'), isTrue);
      expect(same('월드컵공원', '월드컵공원', 372, 'park'), isTrue);
      expect(same('북서울꿈의숲', '북서울 꿈의숲', 256, 'park'), isTrue);
      expect(same('석촌호수 서호', '석촌호수(서호)', 134, 'lake'), isTrue);
      expect(same('서울 어린이 대공원 놀이 동산', '어린이대공원', 292, 'amusement_park'), isTrue);
    });

    test('이름이 똑같으면 종류를 몰라도 300m까지 같은 장소', () {
      expect(same('창경궁', '창경궁', 250), isTrue);
      expect(same('창경궁', '창경궁', 350), isFalse);
    });

    test('가게는 지금처럼 100m 안이어야 같은 가게', () {
      expect(same('스타벅스 하안사거리점', '스타벅스 광명하안점', 90, 'cafe'), isTrue);
      expect(same('스타벅스 하안사거리점', '스타벅스 광명하안점', 150, 'cafe'), isFalse);
      expect(same('국립현대미술관 서울', '두레 국립현대미술관서울점', 113, 'korean_restaurant'), isFalse);
    });

    test('넓은 곳이어도 너무 멀면 다른 장소', () {
      expect(same('국립현대미술관 서울', '국립현대미술관 덕수궁', 1524, 'art_museum'), isFalse);
    });
  });

  group('전화번호·주소로 같은 장소 판단', () {
    bool same(String kakao, String google, double m,
            {String kp = '', String gp = '', String ka = '', String ga = ''}) =>
        PlaceInfoService.isSamePlace(kakao, google,
            meters: m, kakaoPhone: kp, googlePhone: gp, kakaoAddress: ka, googleAddress: ga);

    test('전화번호가 같으면 이름이 달라도 같은 가게', () {
      expect(same('한옥달', '한옥달 레스토랑&바', 250, kp: '02-2265-1234', gp: '02-2265-1234'), isTrue);
      expect(same('가게', 'Some Shop', 400, kp: '02-123-4567', gp: '+82 2-123-4567'), isTrue);
    });

    test('대표번호·안심번호는 같아도 근거로 쓰지 않음', () {
      expect(same('스타벅스 장충점', '스타벅스 동대입구점', 500, kp: '1522-3232', gp: '1522-3232'), isFalse);
      expect(same('가게A', '가게B', 500, kp: '0507-1234-5678', gp: '0507-1234-5678'), isFalse);
    });

    test('도로명 주소가 같고 이름이 비슷하면 같은 곳', () {
      expect(
          same('장충단공원', '장충단 공원', 450,
              ka: '서울 중구 동호로 261', ga: '대한민국 서울특별시 중구 동호로 261'),
          isTrue);
    });

    test('같은 건물이어도 이름이 다르면 다른 가게', () {
      expect(
          same('도치피자 장충', '프릳츠 장충점', 20,
              ka: '서울 중구 동호로24길 27-6', ga: '서울특별시 중구 동호로24길 27-6'),
          isFalse);
    });

    test('도로명 주소만 뽑기', () {
      expect(PlaceInfoService.roadKey('대한민국 서울특별시 중구 동호로 261'), '동호로261');
      expect(PlaceInfoService.roadKey('서울 중구 동호로24길 27-6'), '동호로24길27-6');
      expect(PlaceInfoService.roadKey('서울 중구 을지로3가 123'), '');
    });
  });

  group('좋은 순 점수', () {
    double score(double? rating, int reviews, [int? posts]) =>
        PlaceInfoService.qualityScore(rating: rating, reviews: reviews, recentPosts: posts);

    test('리뷰 2개 5.0점보다 리뷰 500개 4.5점이 위', () {
      expect(score(4.5, 500), greaterThan(score(5.0, 2)));
    });

    test('평점이 같으면 리뷰 많고 요즘 블로그 글 많은 곳이 위', () {
      expect(score(4.4, 300), greaterThan(score(4.4, 30)));
      expect(score(4.4, 100, 12), greaterThan(score(4.4, 100, 0)));
    });

    test('검증된 곳이 정보 없는 곳보다 위, 평점 낮은 곳은 아래', () {
      expect(score(4.3, 200), greaterThan(score(null, 0)));
      expect(score(3.4, 200), lessThan(score(null, 0, 5)));
    });
  });

  group('리뷰 수 규칙', () {
    test('리뷰 5개 미만이면 별점을 믿지 않음', () {
      expect(PlaceInfoService.ratingReliable(5.0, 1), isFalse);
      expect(PlaceInfoService.ratingReliable(4.4, 5), isTrue);
      expect(PlaceInfoService.summaryFor(_place(rating: 5.0, count: 2)), '리뷰 2개뿐');
    });

    test('리뷰가 충분한데 평점이 낮을 때만 제외', () {
      final data = CourseFlowData(mode: FlowMode.solo);
      final visit = DateTime(2026, 10, 29, 19);
      expect(PlaceInfoService.excludeReason(_place(rating: 3.0, count: 30), data, visitAt: visit), '평점 낮음');
      expect(PlaceInfoService.excludeReason(_place(rating: 3.0, count: 4), data, visitAt: visit), isNull);
      expect(PlaceInfoService.excludeReason(_place(), data, visitAt: visit), isNull);
    });
  });
}
