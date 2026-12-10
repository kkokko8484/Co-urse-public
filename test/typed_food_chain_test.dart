import 'package:course_app/services/course_api_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-02 직접 입력한 음식(예: 낙곱새)은 그 음식을 잘하는 집이 먼저다.
/// 비슷하면 개인 가게, 체인 1등이 확실히 나으면 체인, 개인 가게가 없으면 체인 (그 음식이 코스에서 빠지지 않게).
void main() {
  bool better({double? chain, int chainReviews = 500, double? local, int localReviews = 500}) =>
      CourseApiService.chainClearlyBetter(
        chainRating: chain,
        chainReviews: chainReviews,
        localRating: local,
        localReviews: localReviews,
      );

  group('체인 1등이 개인 가게 1등보다 확실히 나은지', () {
    test('평점이 0.2점 안이고 리뷰도 절반 이상이면 비슷하다 → 개인 가게', () {
      expect(better(chain: 4.5, chainReviews: 800, local: 4.4, localReviews: 500), isFalse);
      expect(better(chain: 4.5, chainReviews: 800, local: 4.3, localReviews: 400), isFalse);
    });

    test('평점이 0.2점 넘게 낮으면 체인', () {
      expect(better(chain: 4.6, chainReviews: 900, local: 4.2, localReviews: 600), isTrue);
    });

    test('리뷰가 체인의 절반도 안 되면 체인, 다만 100개면 충분하다', () {
      expect(better(chain: 4.5, chainReviews: 900, local: 4.5, localReviews: 60), isTrue);
      expect(better(chain: 4.3, chainReviews: 900, local: 4.8, localReviews: 150), isFalse);
      expect(better(chain: 4.5, chainReviews: 120, local: 4.5, localReviews: 60), isFalse);
    });

    test('평점을 믿을 수 없으면: 체인이 그렇면 개인 가게, 개인 가게만 그렇면 체인', () {
      expect(better(chain: null, local: 4.0), isFalse);
      expect(better(chain: 4.8, chainReviews: 3, local: 4.0), isFalse);
      expect(better(chain: 4.5, chainReviews: 300, local: null), isTrue);
      expect(better(chain: 4.5, chainReviews: 300, local: 5.0, localReviews: 2), isTrue);
    });
  });

  group('직접 입력한 음식의 체인을 쓸지', () {
    TypedFoodCandidate c(bool chain, double score, double? rating, int reviews) =>
        (chain: chain, score: score, rating: rating, reviews: reviews);

    test('체인이 없으면 안 쓴다', () {
      expect(CourseApiService.typedFoodUsesChain([c(false, 0.7, 4.5, 300)]), isFalse);
      expect(CourseApiService.typedFoodUsesChain(const []), isFalse);
    });

    test('그 음식을 하는 개인 가게가 없으면 체인을 쓴다 (음식이 빠지지 않게)', () {
      expect(CourseApiService.typedFoodUsesChain([c(true, 0.6, 4.2, 900), c(true, 0.5, 4.0, 300)]), isTrue);
    });

    test('좋은 순 1등끼리 비교한다', () {
      // 체인 1등 4.6(1200) vs 개인 1등 4.5(700): 비슷 → 개인 가게
      expect(
        CourseApiService.typedFoodUsesChain([
          c(true, 0.80, 4.6, 1200),
          c(false, 0.75, 4.5, 700),
          c(false, 0.40, 3.9, 20),
        ]),
        isFalse,
      );
      // 체인 1등 4.7(1500) vs 개인 1등 4.1(80): 체인이 확실히 낫다
      expect(
        CourseApiService.typedFoodUsesChain([
          c(false, 0.50, 4.1, 80),
          c(true, 0.85, 4.7, 1500),
        ]),
        isTrue,
      );
    });
  });
}
